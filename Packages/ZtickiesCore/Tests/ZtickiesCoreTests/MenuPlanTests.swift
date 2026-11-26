import Testing
@testable import ZtickiesCore

/// The menu bar menu the owner approved on Nov 17. Expected values come from that menu, not from the code.
@Suite struct MenuPlanTests {
    private func plan(store: Bool = true, openWith: OpenWith = .doubleTap, hover: Bool = true, paused: Bool = false,
                      developer: Bool = false, hotZone: Bool = false, dictation: DictateWith? = .hold,
                      dictating: Bool = false, out: Bool = false) -> MenuPlan {
        MenuPlan(storeAvailable: store, openWith: openWith, hoverEnabled: hover, hoverPaused: paused,
                 dictation: dictation, dictating: dictating, developer: developer, hotZoneShown: hotZone,
                 stickiesOut: out)
    }

    private func titles(_ plan: MenuPlan) -> [String] { plan.entries.map { $0.isSeparator ? "—" : $0.title } }
    private func entry(_ id: MenuPlan.ID, in plan: MenuPlan) -> MenuPlan.Entry? { plan.entries.first { $0.id == id } }

    @Test func theReleaseMenuInItsDefaultState() {
        #expect(titles(plan()) == ["Show Stickies", "New Sticky", "Dictate New Sticky", "—",
                                   "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…", "Quit Ztickies"])
        let p = plan()
        #expect(p.entries.allSatisfy { $0.isEnabled })
        #expect(p.entries.allSatisfy { !$0.isChecked })
        #expect(entry(.newSticky, in: p)?.keys == .newStickyShortcut)
        #expect(entry(.showNotesFolder, in: p)?.isEnabled == true)
        #expect(entry(.settings, in: p)?.keys == .command(","))
        #expect(entry(.quit, in: p)?.keys == .command("q"))
        #expect(entry(.pause, in: p)?.keys == nil)
    }

    @Test func showStickiesShowsTheSmallLineOnlyWithTheDoubleTap() {
        let tap = entry(.showStickies, in: plan(openWith: .doubleTap))
        #expect(tap?.subtitle == "or double-tap Control")
        #expect(tap?.keys == nil)
        let keys = entry(.showStickies, in: plan(openWith: .keys))
        #expect(keys?.subtitle == nil)
        #expect(keys?.keys == .openShortcut)
    }

    @Test func theSmallLineAndTheKeysNeverShowTogether() {
        for openWith in OpenWith.allCases {
            for developer in [true, false] {
                for store in [true, false] {
                    let show = entry(.showStickies, in: plan(store: store, openWith: openWith, developer: developer))
                    #expect(show != nil)
                    #expect((show?.subtitle == nil) != (show?.keys == nil))
                }
            }
        }
        for dictation in [DictateWith.hold, .keys, nil] {
            for dictating in [true, false] {
                for openWith in OpenWith.allCases {
                    for out in [true, false] {
                        for item in plan(openWith: openWith, dictation: dictation, dictating: dictating,
                                         out: out).entries {
                            #expect(!(item.subtitle != nil && item.keys != nil))
                        }
                    }
                }
            }
        }
        // Only Show Stickies and Dictate New Sticky have a small line.
        #expect(plan().entries.filter { $0.subtitle != nil }.map(\.id) == [.showStickies, .dictate])
        #expect(plan(out: true).entries.filter { $0.subtitle != nil }.map(\.id) == [.showStickies, .dictate])
    }

    @Test func dictateNewStickyNamesTheWayToDictate() {
        let hold = entry(.dictate, in: plan(dictation: .hold))
        #expect(hold?.title == "Dictate New Sticky")
        #expect(hold?.subtitle == "Press Control once, let go, then press and hold it while you talk")
        #expect(hold?.keys == nil)
        #expect(hold?.isEnabled == true)
        let keys = entry(.dictate, in: plan(dictation: .keys))
        #expect(keys?.subtitle == nil)
        #expect(keys?.keys == .dictateShortcut)
    }

    @Test func withDictationOffTheLineIsLeftOut() {
        #expect(entry(.dictate, in: plan(dictation: nil)) == nil)
        #expect(titles(plan(dictation: nil)) == ["Show Stickies", "New Sticky", "—", "Pause Opening at Top of Screen",
                                                 "—", "Show Notes in Finder", "Settings…", "Quit Ztickies"])
    }

    @Test func whileDictatingTheLineStopsAndSaves() {
        for dictation in [DictateWith.hold, .keys] {
            let stop = entry(.dictate, in: plan(dictation: dictation, dictating: true))
            #expect(stop?.title == "Stop and Save Sticky")
            #expect(stop?.subtitle == nil)
            #expect(stop?.keys == nil)
            #expect(stop?.isEnabled == true)
        }
    }

    @Test func pauseSaysResumeWhilePausedAndIsNeverTicked() {
        #expect(entry(.pause, in: plan(paused: false))?.title == "Pause Opening at Top of Screen")
        #expect(entry(.pause, in: plan(paused: true))?.title == "Resume Opening at Top of Screen")
        #expect(entry(.pause, in: plan(paused: true))?.isChecked == false)
        #expect(entry(.pause, in: plan(paused: true))?.isEnabled == true)
    }

    @Test func withHoverOffThePauseLineAndOneSeparatorAreGone() {
        #expect(titles(plan(hover: false)) == ["Show Stickies", "New Sticky", "Dictate New Sticky", "—", "Show Notes in Finder", "Settings…",
                                               "Quit Ztickies"])
        #expect(titles(plan(hover: false, paused: true)) == titles(plan(hover: false)))
        #expect(entry(.pause, in: plan(hover: false, developer: true)) == nil)
    }

    @Test func separatorsAreNeverDoubledLeadingOrTrailing() {
        for store in [true, false] {
            for openWith in OpenWith.allCases {
                for hover in [true, false] {
                    for paused in [true, false] {
                        for developer in [true, false] {
                            for dictation in [DictateWith.hold, .keys, nil] {
                                for dictating in [true, false] {
                                    for out in [true, false] {
                                        let entries = plan(store: store, openWith: openWith, hover: hover,
                                                           paused: paused, developer: developer,
                                                           dictation: dictation, dictating: dictating,
                                                           out: out).entries
                                        #expect(entries.first?.isSeparator == false)
                                        #expect(entries.last?.isSeparator == false)
                                        for (a, b) in zip(entries, entries.dropFirst()) {
                                            #expect(!(a.isSeparator && b.isSeparator))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func withNoStoreTheFirstLineSaysSoAndNewStickyIsOff() {
        let p = plan(store: false)
        #expect(titles(p) == ["Stickies Unavailable", "Show Stickies", "New Sticky", "Dictate New Sticky", "—",
                              "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…", "Quit Ztickies"])
        #expect(p.entries.first?.id == .unavailable)
        #expect(p.entries.first?.isEnabled == false)
        #expect(entry(.newSticky, in: p)?.isEnabled == false)
        #expect(entry(.showNotesFolder, in: p)?.isEnabled == false)
        #expect(entry(.dictate, in: p)?.isEnabled == false)
        #expect(entry(.showStickies, in: p)?.isEnabled == true)
        #expect(entry(.settings, in: p)?.isEnabled == true)
        #expect(entry(.quit, in: p)?.isEnabled == true)
        #expect(entry(.unavailable, in: plan(store: true)) == nil)
    }

    @Test func developerOnlyInADeveloperBuildDirectlyAboveQuit() {
        #expect(entry(.developer, in: plan(developer: false)) == nil)
        let p = plan(developer: true)
        #expect(titles(p) == ["Show Stickies", "New Sticky", "Dictate New Sticky", "—",
                              "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…", "Developer", "Quit Ztickies"])
        guard let developer = entry(.developer, in: p) else { Issue.record("no Developer line"); return }
        #expect(developer.isEnabled)
        #expect(developer.children.map(\.title) == ["Add 12 Sample Stickies", "Show Hot Zone",
                                                    "Motion Lab", "Start Tutorial as on First Launch"])
        #expect(developer.children.map(\.id) == [.addSamples, .showHotZone, .motionLab, .startTutorial])
        #expect(developer.children.allSatisfy { $0.isEnabled })
        // Only the top-level ids of a release build, plus Developer: nothing else Debug-only at the top.
        #expect(Set(p.entries.map(\.id)).subtracting(Set(plan().entries.map(\.id))) == [.developer])
    }

    @Test func theDeveloperChildrenKeepTheirRules() {
        let noStore = entry(.developer, in: plan(store: false, developer: true))?.children ?? []
        #expect(noStore.first { $0.id == .addSamples }?.isEnabled == false)
        #expect(noStore.first { $0.id == .showHotZone }?.isEnabled == true)
        #expect(noStore.first { $0.id == .motionLab }?.isEnabled == true)
        #expect(noStore.first { $0.id == .startTutorial }?.isEnabled == true)
        let off = entry(.developer, in: plan(developer: true, hotZone: false))?.children ?? []
        let on = entry(.developer, in: plan(developer: true, hotZone: true))?.children ?? []
        #expect(off.first { $0.id == .showHotZone }?.isChecked == false)
        #expect(on.first { $0.id == .showHotZone }?.isChecked == true)
        #expect(on.filter(\.isChecked).map(\.id) == [.showHotZone])
    }

    @Test func onlyFinderUsesNotesAndNoTopLevelTitleSaysHover() {
        for store in [true, false] {
            for hover in [true, false] {
                for paused in [true, false] {
                    for developer in [true, false] {
                        for item in plan(store: store, hover: hover, paused: paused, developer: developer).entries {
                            #expect(item.title.lowercased().contains("notes") == (item.id == .showNotesFolder))
                            #expect(!item.title.lowercased().contains("hover"))
                        }
                    }
                }
            }
        }
    }

    // "Put Away Stickies" (plan task 4; design 4.3): only while a dictated sticky is out, right after the dictate
    // line, or after New Sticky when dictation is off.
    @Test func withNoStickyOutTheMenuIsUnchanged() {
        #expect(titles(plan(out: false)) == ["Show Stickies", "New Sticky", "Dictate New Sticky", "—",
                                             "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…", "Quit Ztickies"])
        #expect(entry(.putAwayStickies, in: plan(out: false)) == nil)
        #expect(entry(.putAwayStickies, in: plan(dictation: nil, dictating: false, out: false)) == nil)
    }

    @Test func withAStickyOutPutAwayStickiesFollowsTheDictateLine() {
        #expect(titles(plan(out: true)) == ["Show Stickies", "New Sticky", "Dictate New Sticky", "Put Away Stickies",
                                            "—", "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…",
                                            "Quit Ztickies"])
        for store in [true, false] {
            let away = entry(.putAwayStickies, in: plan(store: store, out: true))
            #expect(away?.subtitle == nil)
            #expect(away?.keys == nil)
            #expect(away?.isEnabled == true)
            #expect(away?.isChecked == false)
        }
    }

    @Test func withDictationOffPutAwayStickiesFollowsNewSticky() {
        #expect(titles(plan(dictation: nil, out: true)) == ["Show Stickies", "New Sticky", "Put Away Stickies", "—",
                                                             "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…",
                                                             "Quit Ztickies"])
    }

    @Test func whileDictatingPutAwayStickiesFollowsStopAndSave() {
        #expect(titles(plan(dictating: true, out: true)) == ["Show Stickies", "New Sticky", "Stop and Save Sticky",
                                                              "Put Away Stickies", "—",
                                                              "Pause Opening at Top of Screen", "—", "Show Notes in Finder", "Settings…",
                                                              "Quit Ztickies"])
    }
}
