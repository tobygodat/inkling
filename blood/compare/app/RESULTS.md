# Shell comparison

Reference branch `origin/t3/TOB-653-line-header` at `da36d60e2eea9edf3a658779178d4a77a4b23e5c`.
The branch updates the iPhone reading/line and reading/quiet montages. Its
individual Inbox PNGs are the same as the checkout's. The montages show
the new dock and header, so compare those visually. RGB counts below use
the individual native-size PNGs converted to sRGB. They include the system
chrome, text rasterization and paper colors.

| Inbox | Resolution | Different pixels |
|---|---|---|
| Mac Light | 2560 × 1600 | 2,684,199 / 4,096,000 |
| Mac Dark | 2560 × 1600 | 2,730,389 / 4,096,000 |
| iPhone Light | 1206 × 2622 | 770,915 / 3,162,132 |

- Mac renders just the content view. The rounded window corners, traffic
  lights, title bar controls, sidebar toggle, sidebar icons and counts are
  absent. Sidebar text is centered, the rows are taller, and Ask is a fourth
  button there. The Swift reader has a bottom Ask pill.
- The Mac list starts higher, with a larger serif heading, no add/search or
  filter controls, no thumbnails, separators or progress marks. Row origins,
  selection fills and margins differ. The unoccupied scroll area has a
  different background. The detail shows back and Aa in place of the
  toolbar. Title, column margins, body wrapping and line spacing differ.
  Author/site/time and the inline painting are absent. Settings only shows
  appearance choice. The two text baselines agree within half a point.
- iPhone uses the live Simulator status bar. Its heading has no profile,
  filter, search or add buttons. The filter strip, row images, dividers
  and fractional progress marks are absent. Titles and metadata start
  higher and use different spacing. The five-slot dock follows the branch
  instead of the older floating dock. Symbol sizes, label positions, line
  thickness, Ask circle, fading paper and the selected treatment differ.
- The plain page shows a fixed heading, back glyph, percentage and Aa.
  The Swift reference carries words separately and collapses the title as
  the reader scrolls. The plain page keeps the dock visible, has no links,
  images or rich text, and uses different text insets and leading.
  Accessibility rows wrap. Dock captions stay compact.
- The standalone journey passed. The unchanged Swift page journey passed
  both short swipes, then returned to the list and failed its native
  navigation bar check for open-profile at PageJourneys.swift line 32.
  Later Profile and Sources steps were not reached. No claim of full parity.
