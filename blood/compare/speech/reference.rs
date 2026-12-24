use std::io::{self, BufRead};
use loqui_g2p::{Dialect, G2p, OovFallback};

#[derive(Debug)]
pub enum InklingError {
    InvalidRequest { message: String },
}

mod kokoro {
    include!(concat!(env!("OUT_DIR"), "/kokoro.rs"));
}

fn main() {
    let args: Vec<_> = std::env::args().collect();
    if args.len() == 1 {
        let g = G2p::new(Dialect::American, OovFallback::Neural).unwrap();
        for line in io::stdin().lock().lines() {
            println!("{}", g.phonemize(&line.unwrap()));
        }
        return;
    }
    let model_path = &args[1];
    let style_path = &args[2];
    let out_dir = &args[3];
    let save_raw = args.get(4).map(|s| s == "--raw").unwrap_or(false);
    std::fs::create_dir_all(out_dir).unwrap();
    let style = std::fs::read(style_path).unwrap();
    let k = kokoro::Kokoro::open(model_path.clone()).unwrap();
    for (i, line) in io::stdin().lock().lines().enumerate() {
        let line = line.unwrap();
        if line.is_empty() {
            continue;
        }
        let v: Vec<_> = line.split('\t').collect();
        let warmth: f32 = v.get(5).and_then(|s| s.parse::<i32>().ok()).unwrap_or(0) as f32 / 100.0;
        let brightness: f32 = v.get(6).and_then(|s| s.parse::<i32>().ok()).unwrap_or(0) as f32 / 100.0;
        let d = kokoro::Delivery {
            pace: v[2].parse().unwrap(),
            gain_db: v[3].parse().unwrap(),
            pause_ms: v[4].parse().unwrap(),
            warmth,
            brightness,
        };
        if save_raw {
            unsafe { std::env::set_var("INK_RAW_OUT", format!("{out_dir}/{i}.raw")); }
        }
        let wav = k.speak(v[0].into(), style.clone(), d).unwrap();
        std::fs::write(format!("{out_dir}/{i}.rust.wav"), wav).unwrap();
    }
}
