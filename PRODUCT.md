# Product

## Users
One writer, first Toby, who drafts on a Mac and an iPhone and already pays for an AI API key.

## Purpose
A place to write that stays out of the way, with an AI editor that proposes changes the writer accepts
or rejects one at a time. It also reads: EPUBs and PDFs with text, reflowed in a look of the reader's
own or the same one as the page, scrolled or in pages, with the place in each book kept.

## Positioning
Not a chat window beside a document and not a subscription. The AI is bring-your-own-key: Claude,
Gemini or ChatGPT. No account is needed. Keys live in the Keychain and writing goes only to the
provider the writer picked. Signing in to Inkling's own server with Google is optional (ADR 0004):
it turns on sync, Readwise and agents away from the Mac. Signed in, each device sends Inkling's
server, a Cloudflare Worker that only the writer's Google account can use, its documents, its books
(their text, the parsed book, its pictures and the cover, never the original file) and where it is in each one,
and takes back what the other devices sent. Signed out, nothing goes to it. AI keys and the
feedback link never leave the Keychain. An agent the writer connects reads the library and the
documents but never changes them. Find books only looks through folders on the device.

## Principles
- The page comes first. Nothing shows that the writer didn't ask for.
- The AI never changes the draft on its own. Every change is shown and is the writer's to accept.
- Rejecting is as cheap as accepting.
- Nothing in the reader moves the text under the reader's eyes except their own scrolling.
- It should be fun to use, not just quiet.
- Images on the page load from local files only. A remote image shows its alt text, so opening a
  draft never sends a request the writer didn't ask for.

## Accessibility
Text and labels meet 4.5:1 contrast in Light and Dark; a Custom look is the writer's own. Touch targets on iPhone are at least 44 pt. Accepted and rejected
changes differ by more than colour. VoiceOver reads the page as an editable text whose value is the
Markdown source, a formula as "Formula" and its TeX, and an image as its alt text.
