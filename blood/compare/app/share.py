#!/usr/bin/env python3
"""Deals phone journeys out to several Macs.

  share.py I/N CLASS[/test]…   prints the I-th of N shares, one journey a line

A journey that runs in Light and Dark is dealt as two, test@light and test@dark, as apple/snap.sh
does. The longest go first, each to the share with the fewest seconds so far.
"""
import pathlib, re, sys

# Median seconds on a GitHub Mac, 2026-12-23. An unlisted journey counts as 60.
SECONDS = {
    "testEveryScreenInLightAndDark": 351, "testReadSourceNotesAndPreview": 177,
    "testReadwiseBackfillAndRefresh": 175, "SettingsPictures": 158, "testReceiveSharedArticle": 149,
    "testSignInSyncInboxFeedsAndReadwise": 143, "testReadingDetailsAndAsk": 134,
    "testSwipeAPageBackAndTurnItRound": 129, "testLibraryFiltersAndArchive": 123,
    "testFollowAndFileInLibrary": 118, "testAutoPaperFollowsTheAppearanceChosenWhileReading": 113,
    "testAskAnswersWithACitationAcrossTabs": 108, "testPushAndPop": 107, "testWritingPage": 94,
    "testReaderKeepsItsPlace": 92, "testPinShortcutToTabBar": 91, "testOpenALongBookAtItsPlace": 83,
    "testChaptersAndFootnotes": 81, "FoundationJourney": 74, "testImportReaderBooksAndFiles": 40,
    "testReadwiseResumesAnInterruptedImport": 36, "testAMissingIconComesByItself": 36,
    "testOtherSourcesShareAnArticle": 34, "testReadingActivityAndProgress": 31, "ShellPictures": 24,
    "testRetryUnreadableDraft": 12,
}


def in_both_appearances():
    """The journeys in apple/Snapshots/Phone that loop over `appearances`."""
    names, test = set(), None
    for file in sorted((pathlib.Path(__file__).parents[3] / "apple/Snapshots/Phone").glob("*.swift")):
        for line in file.read_text().splitlines():
            if found := re.search(r"func (test\w*)", line):
                test = found[1]
            elif "for name in appearances" in line and test:
                names.add(test)
    return names


def deal(journeys, count, both):
    runs = []
    for journey in dict.fromkeys(journeys):
        name = journey.split("/")[-1]
        took = SECONDS.get(name, 60)
        if name in both:
            runs += [(took / 2, f"{journey}@{appearance}") for appearance in ("light", "dark")]
        else:
            runs.append((took, journey))
    shares = [[0, []] for _ in range(count)]
    for took, run in sorted(runs, key=lambda run: (-run[0], run[1])):
        share = min(shares, key=lambda share: share[0])
        share[0] += took
        share[1].append(run)
    return [share[1] for share in shares]


if __name__ == "__main__":
    index, count = map(int, sys.argv[1].split("/"))
    print("\n".join(deal(sys.argv[2:], count, in_both_appearances())[index - 1]))
