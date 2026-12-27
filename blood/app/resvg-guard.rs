//! Draws a file from the web where nothing it does can end the app. `resvg.sh` builds this into the
//! C library.
//!
//! Each drawing has a thread to itself. If it panics, or uses too much memory or time, its large
//! blocks are freed and the thread is parked for good, so nothing is unwound or half torn down. The
//! caller is told there is no picture, and is expected not to ask again.

use crate::{resvg_options, resvg_transform};
use resvg::{tiny_skia, usvg};
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::ptr::null_mut;
use std::sync::{Arc, Condvar, Mutex, Once};

const MEMORY: usize = 384 << 20;
/// Of the processor's time, so that a busy phone doesn't lose pictures.
const NANOSECONDS: u64 = 1_500_000_000;
const LARGE: usize = 32 << 10;
const SLOTS: usize = 4096;

struct Work {
    used: usize,
    asked: u32,
    top: usize,
    large: [(*mut u8, usize); SLOTS],
    done: Arc<(Mutex<Option<bool>>, Condvar)>,
}

thread_local! { static WORK: Cell<*mut Work> = const { Cell::new(null_mut()) } }

unsafe extern "C" {
    fn clock_gettime_nsec_np(clock: u32) -> u64;
    fn qos_class_self() -> u32;
    fn pthread_set_qos_class_self_np(class: u32, relative: i32) -> i32;
}

struct Counted;
#[global_allocator]
static COUNTED: Counted = Counted;

unsafe impl GlobalAlloc for Counted {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        unsafe { take(layout, false) }
    }
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        unsafe { take(layout, true) }
    }
    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        let work = WORK.with(Cell::get);
        if !work.is_null() {
            let work = unsafe { &mut *work };
            work.used = work.used.saturating_sub(layout.size());
            if layout.size() >= LARGE {
                if let Some(i) = work.large[..work.top].iter().rposition(|b| b.0 == block) {
                    work.top -= 1;
                    work.large[i] = work.large[work.top];
                }
            }
        }
        unsafe { System.dealloc(block, layout) }
    }
}

unsafe fn take(layout: Layout, zeroed: bool) -> *mut u8 {
    let work = WORK.with(Cell::get);
    if !work.is_null() {
        let work = unsafe { &mut *work };
        work.asked = work.asked.wrapping_add(1);
        let late = (layout.size() >= LARGE || work.asked % 256 == 0)
            && unsafe { clock_gettime_nsec_np(16) } > NANOSECONDS;
        if late || work.used + layout.size() > MEMORY || (layout.size() >= LARGE && work.top == SLOTS) {
            give_up();
        }
    }
    let block = unsafe { if zeroed { System.alloc_zeroed(layout) } else { System.alloc(layout) } };
    if !work.is_null() {
        if block.is_null() {
            give_up();
        }
        let work = unsafe { &mut *work };
        work.used += layout.size();
        if layout.size() >= LARGE {
            work.large[work.top] = (block, layout.size());
            work.top += 1;
        }
    }
    block
}

/// Ends a drawing from wherever it is. Its thread never runs its own code again.
fn give_up() -> ! {
    let work = unsafe { &mut *WORK.with(|w| w.replace(null_mut())) };
    for &(block, size) in &work.large[..work.top] {
        // Every block this large is a list or a picture, which align to 16 bytes or less.
        unsafe { System.dealloc(block, Layout::from_size_align_unchecked(size, 16)) }
    }
    finish(&work.done, false);
    loop {
        std::thread::park();
    }
}

fn finish(done: &(Mutex<Option<bool>>, Condvar), drawn: bool) {
    *done.0.lock().unwrap_or_else(|e| e.into_inner()) = Some(drawn);
    done.1.notify_one();
}

struct Page(*const u8, usize, *const resvg_options, *mut u8);
unsafe impl Send for Page {}

/// Draws `svg` into `pixels`, `width` by `height` with four bytes each, and returns whether it could.
/// `place` gives the whole drawing's width in `a` and height in `d`, and where it starts in `e` and `f`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_svg_draw(
    svg: *const u8,
    length: usize,
    options: *const resvg_options,
    place: resvg_transform,
    width: u32,
    height: u32,
    pixels: *mut u8,
) -> bool {
    static HOOK: Once = Once::new();
    HOOK.call_once(|| {
        let usual = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            if WORK.with(Cell::get).is_null() { usual(info) } else { give_up() }
        }))
    });
    // One at a time, so the most memory a page can ask for is one drawing's.
    static TURN: Mutex<()> = Mutex::new(());
    let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
    let done = Arc::new((Mutex::new(None), Condvar::new()));
    let page = Page(svg, length, options, pixels);
    let class = unsafe { qos_class_self() };
    let theirs = done.clone();
    let started = std::thread::Builder::new().stack_size(4 << 20).spawn(move || {
        let page = page;
        unsafe { pthread_set_qos_class_self_np(class, 0) };
        let mut work = Box::new(Work { used: 0, asked: 0, top: 0, large: [(null_mut(), 0); SLOTS], done: theirs });
        WORK.with(|w| w.set(&mut *work));
        let drawn = draw(&page, place, width, height);
        WORK.with(|w| w.set(null_mut()));
        finish(&work.done, drawn);
    });
    if started.is_err() {
        return false;
    }
    let mut end = done.0.lock().unwrap_or_else(|e| e.into_inner());
    loop {
        if let Some(drawn) = *end {
            return drawn;
        }
        end = done.1.wait(end).unwrap_or_else(|e| e.into_inner());
    }
}

fn draw(page: &Page, place: resvg_transform, width: u32, height: u32) -> bool {
    let data = unsafe { std::slice::from_raw_parts(page.0, page.1) };
    let options = unsafe { &*page.2 };
    let Ok(tree) = usvg::Tree::from_data(data, &options.options, &options.resolvers()) else { return false };
    let size = tree.size();
    let Some(length) = (width as usize).checked_mul(height as usize).and_then(|n| n.checked_mul(4)) else { return false };
    let pixels = unsafe { std::slice::from_raw_parts_mut(page.3, length) };
    let Some(mut to) = tiny_skia::PixmapMut::from_bytes(pixels, width, height) else { return false };
    let at = tiny_skia::Transform::from_row(place.a / size.width(), 0.0, 0.0, place.d / size.height(), place.e, place.f);
    resvg::render(&tree, at, &mut to);
    true
}
