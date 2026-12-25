# Names the two apps share

`run.sh` writes every setting and shared link from one app and reads it from the other, both ways. It
uses throwaway defaults and folders, never the real Keychain, App Group or Inkling data.

**Run** rows are proven by the driver. **Read** rows come from reading both apps' code.

| Name | Same? | How |
| --- | --- | --- |
| `appearance`, `inkling.readerControls`, `inkling.readerMargin`, `inkling.matchReadingPaper` | Yes | Run |
| `inkling.readerProgress`, `inkling.tabLabels`, `inkling.tabHaptics`, `inkling.dailyReadingMinutes` | Yes | Run |
| `inkling.narration.rate`, `inkling.narration.voice` | Yes | Run |
| `inkling.tabShortcuts`, and the older `inkling.pinnedTabs` | Yes | Run |
| `PendingArticles/<sha256 of the address>.link` | Yes, since hosts are written the way Foundation writes them | Run |
| `sharedLinksGoToLibrary` in the App Group | Yes | Read |
| App Group `group.<bundle ID>`, extension `<bundle ID>.share` | Yes, from the same Info.plist files | Read |
| Keychain service `com.tobygodat.inkling`: one account per AI provider, and `server-sign-in` | Yes, only with `INKLING_DATA_FOLDER=Inkling` | Read |
| Keychain service `<bundle ID>.sources`, one account per source | Yes | Read |
| `inkling://callback` on iPhone, a loopback address on the Mac | Yes | Read |
| Background task `<bundle ID>.book-audio` | Yes | Read |
| `Application Support/Inkling`, `InklingVoices`, `InklingBookAudio` | Yes, only with `INKLING_DATA_FOLDER=Inkling` | Read |
| Backup exclusion and file protection | Yes | Read |
| The Mac window's saved frame | No. Each app keeps its own, so the window opens in its default place once | Read |

`blood/build.sh` refuses a shipping bundle ID passed without `INKLING_DATA_FOLDER`, because that app
would open empty and signed out.

## Not proven here

- Keychain access between the two signed apps. The Mac app needs the same Developer ID and bundle ID
  as the Swift one, and the iPhone app the same team and bundle ID. No script signs a Blood app that way yet.
- A host typed with separate accent marks (`u` followed by U+0308). Foundation joins them first and
  Blood does not, so the Swift app would skip that queued link.
