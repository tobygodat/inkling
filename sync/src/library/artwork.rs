//! Inline images start at 1. Reserve 0.icon and 0.lead for the two optional
//! pieces of article artwork, using the existing numbered-image API. Their
//! local extensions come from the bytes. Older apps can still read the book.

use super::{Api, Body, Entry, Error, Method, Outcome, Prepared, import, write_atomic};
use inkling_books::article::Artwork;
use inkling_books::library::{store_artwork, stored_image};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Default, Serialize, Deserialize)]
struct Receipt {
    picture: Option<String>,
    icon: Option<String>,
    checked: u64,
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs()
}

fn remember(folder: &Path, picture: &Option<String>, icon: &Option<String>) {
    let receipt = Receipt { picture: picture.clone(), icon: icon.clone(), checked: now() };
    if let Ok(bytes) = serde_json::to_vec(&receipt) {
        let _ = fs::create_dir_all(folder);
        let _ = write_atomic(&folder.join("artwork-sync.json"), &bytes);
    }
}

fn send(api: &Api, dir: &Path, entry: &Entry, kind: Artwork) -> Result<(), Error> {
    let Some(rel) = stored_image(dir, &entry.id, kind) else { return Ok(()) };
    let Ok(bytes) = fs::read(dir.join(&rel)) else { return Ok(()) };
    if kind.filename(&bytes).is_some() {
        api.send(Method::Put, &format!("/v1/books/{}/images/0.{}", entry.id.0, kind.stem()), Body::Bytes(&bytes))?;
    }
    Ok(())
}

fn get(api: &Api, dir: &Path, book: &mut Prepared, kind: Artwork) -> Result<(), Error> {
    let target = match kind {
        Artwork::Icon => &mut book.icon,
        Artwork::Lead => &mut book.picture,
    };
    if target.is_some() {
        return Ok(());
    }
    let path = format!("/v1/books/{}/images/0.{}", book.id.0, kind.stem());
    match api.send(Method::Get, &path, Body::None) {
        Ok(bytes) => *target = store_artwork(dir, &book.id, kind, &bytes).map_err(|e| Error::Local(e.to_string()))?,
        Err(Error::Refused { status: 404, .. }) => {}
        Err(e) => return Err(e),
    }
    Ok(())
}

pub(super) fn upload(api: &Api, dir: &Path, entry: &Entry) -> Result<(), Error> {
    send(api, dir, entry, Artwork::Lead)?;
    send(api, dir, entry, Artwork::Icon)?;
    remember(&dir.join(import::image_dir(&entry.id)), &entry.picture, &entry.icon);
    Ok(())
}

pub(super) fn download(api: &Api, dir: &Path, book: &mut Prepared) -> Result<(), Error> {
    get(api, dir, book, Artwork::Lead)?;
    get(api, dir, book, Artwork::Icon)?;
    remember(&dir.join(import::image_dir(&book.id)), &book.picture, &book.icon);
    Ok(())
}

/// Older uploads don't announce their artwork. Exchange just the missing
/// files, never replacing the synced chapters or their highlight offsets.
pub(super) fn repair(api: &Api, dir: &Path, entry: &Entry, budget: &mut usize, out: &mut Outcome) {
    let folder = dir.join(import::image_dir(&entry.id));
    let last: Receipt = fs::read(folder.join("artwork-sync.json")).ok().and_then(|bytes| serde_json::from_slice(&bytes).ok()).unwrap_or_default();
    let present = |path: &Option<String>| path.as_ref().filter(|p| dir.join(p).is_file()).cloned();
    let picture = present(&entry.picture);
    let icon = present(&entry.icon);
    if last.picture == picture && last.icon == icon && ((picture.is_some() && icon.is_some()) || now().saturating_sub(last.checked) < 86_400) {
        return;
    }
    *budget -= 1;
    let Ok(book) = inkling_books::load(dir, &entry.id) else { return };
    let mut prepared = Prepared::of(&book);
    prepared.picture = picture.clone();
    prepared.icon = icon.clone();
    for (kind, local, prior) in [(Artwork::Lead, &picture, &last.picture), (Artwork::Icon, &icon, &last.icon)] {
        let result = if local.is_none() {
            get(api, dir, &mut prepared, kind)
        } else if local != prior {
            send(api, dir, entry, kind)
        } else {
            Ok(())
        };
        if let Err(error) = result {
            out.problems.push(format!("Couldn't sync artwork for {}: {error}", entry.title));
            return;
        }
    }
    remember(&folder, &prepared.picture, &prepared.icon);
    if prepared.picture != picture || prepared.icon != icon {
        out.artwork.push(prepared);
    }
}
