@testable import Intent
import SwiftUI
import Testing

@MainActor
struct AssistantLauncherLayoutTests {
    @Test(arguments: [3, 4, 5, 6])
    func allMenuActionsFitWhenMinimumWidthsAreAvailable(actionCount: Int) {
        let count = CGFloat(actionCount)
        let spacing: CGFloat = 8
        let minimumWidth: CGFloat = 152
        let minimumRowWidth = count * minimumWidth + (count - 1) * spacing
        for width in stride(from: minimumRowWidth, through: 1400, by: 1) {
            let tile = HomeActionTiles.tileWidth(in: width, actionCount: actionCount, accessibility: false)
            #expect(tile >= minimumWidth)
            #expect(tile <= 192)
            #expect(tile * count + (count - 1) * spacing <= width + 0.001)
        }
        #expect(HomeActionTiles.tileWidth(in: minimumRowWidth, actionCount: actionCount, accessibility: false) == minimumWidth)
        #expect(HomeActionTiles.columnCount(in: minimumRowWidth - 1, actionCount: actionCount, accessibility: false) == actionCount - 1)
    }

    @Test func carouselCapsHeightAndWidensCardsForAccessibilityText() {
        #expect(HomeActionTiles.carouselHeight(content: 240, container: 800) == 240)
        #expect(HomeActionTiles.carouselHeight(content: 760, container: 400) == 300)
        #expect(HomeActionTiles.carouselTileWidth(in: 354, accessibility: false) == 192)
        #expect(HomeActionTiles.carouselTileWidth(in: 354, accessibility: true) == 354)
        #expect(HomeActionTiles.carouselTileWidth(in: 0, accessibility: true) == 192)
    }

    @Test func menuWrapsCardsOnNarrowScreensAndUsesOneColumnForAccessibilityText() {
        #expect(HomeActionTiles.tileWidth(in: 352, actionCount: 5, accessibility: false) == 172)
        #expect(HomeActionTiles.tileWidth(in: 320, actionCount: 5, accessibility: false) == 156)
        #expect(HomeActionTiles.tileWidth(in: 352, actionCount: 5, accessibility: true) == 352)
        #expect(HomeActionTiles.tileWidth(in: 900, actionCount: 5, accessibility: true) == 900)
        #expect(HomeActionTiles.columnCount(in: 620, actionCount: 5, accessibility: false) == 3)
        #expect(HomeActionTiles.columnCount(in: 352, actionCount: 5, accessibility: false) == 2)
    }

    @Test(arguments: [1, 3, 4, 5, 6])
    func menuColumnsNeverOverflowTheirContainer(actionCount: Int) {
        for accessibility in [false, true] {
            for width in stride(from: CGFloat(0), through: 1400, by: 1) {
                let columns = HomeActionTiles.columnCount(in: width, actionCount: actionCount, accessibility: accessibility)
                let tile = HomeActionTiles.tileWidth(in: width, actionCount: actionCount, accessibility: accessibility)
                #expect(columns >= 1 && columns <= actionCount)
                #expect(tile * CGFloat(columns) + CGFloat(columns - 1) * 8 <= width + 0.001)
            }
        }
    }

    @Test func spatialControlsAreModestlyLargerAndFartherFromResizeCorner() {
        let old = AssistantLauncherLayout.handheld
        let spatial = AssistantLauncherLayout.spatial
        #expect(spatial.diameter > old.diameter)
        #expect(spatial.diameter <= old.diameter * 1.25)
        #expect(spatial.closeSize > old.closeSize)
        #expect(spatial.closeSize <= old.closeSize * 1.25)
        #expect(spatial.horizontalInset >= old.horizontalInset + 24)
        #expect(spatial.launcherBottomInset >= old.launcherBottomInset + 24)
        #expect(spatial.menuBottomInset >= old.menuBottomInset + 24)
    }

    @Test func menuAndLauncherKeepTheSameTrailingEdgeAtNarrowWidths() {
        let layout = AssistantLauncherLayout.spatial
        #expect(layout.tileExtraInset + 24 == layout.horizontalInset)
        for width: CGFloat in [320, 390, 700, 1400] {
            #expect(width - 2 * layout.horizontalInset >= layout.diameter)
            #expect(width - 2 * layout.horizontalInset >= 160, "at least one full action card fits")
        }
    }

    @Test func handheldLayoutRemainsUnchanged() {
        let layout = AssistantLauncherLayout.handheld
        #expect(layout.diameter == 80)
        #expect(layout.closeSize == 48)
        #expect(layout.horizontalInset == 24)
        #expect(layout.launcherBottomInset == 12)
        #expect(layout.menuBottomInset == 24)
        #expect(layout.tileExtraInset == 0)
        #expect(layout.scrollClearance == 104)
    }

    @Test func hostedControlUsesItsVisibleSizeAndKeepsPaddingOutsideTheButton() {
        for layout in [AssistantLauncherLayout.handheld, .spatial] {
            for isOpen in [false, true] {
                let control = AssistantLaunchButton(isOpen: isOpen, layout: layout) {}
                let host = UIHostingController(rootView: control)
                let size = host.sizeThatFits(in: CGSize(width: 320, height: 300))
                let diameter = isOpen ? layout.closeSize : layout.diameter
                #expect(size.height == diameter)
                #expect(size.width == diameter + 2 * layout.horizontalInset)
            }
        }
    }

    @Test func duoMenuAlignsCopyAndOrderWithIPhoneWhileKeepingNewWorkspace() {
        let assistant = WorkspaceActionLauncher.assistantTile(canUseAssistant: true, isHosted: false, usesVerticalBar: true)
        let hidden = WorkspaceActionLauncher.resolvedHiddenActions([], usesVerticalBar: true)
        let actions = HomeActionTiles.visibleActions(
            allowsWorkspaceCreation: true,
            assistant: assistant,
            showsWorkspaceList: true,
            showsPullRequests: true,
            hiddenActions: hidden
        )
        #expect(actions == [.workspace, .assistant, .workspaces, .pullRequests, .connections, .settings])
        #expect(actions.map { HomeActionTiles.title(for: $0, assistant: assistant) } == [
            "New Workspace",
            "Assistant",
            "Workspaces",
            "Pull Requests",
            "Connections",
            "Settings"
        ])
    }

    @Test func hostedIPhoneAndNonDuoMenusKeepTheirDistinctTileSets() {
        let hostedAssistant = WorkspaceActionLauncher.assistantTile(canUseAssistant: true, isHosted: true, usesVerticalBar: false)
        let hostedHidden = WorkspaceActionLauncher.resolvedHiddenActions([.workspace, .appearance], usesVerticalBar: false)
        let hostedActions = HomeActionTiles.visibleActions(
            allowsWorkspaceCreation: true,
            assistant: hostedAssistant,
            showsWorkspaceList: true,
            showsPullRequests: true,
            hiddenActions: hostedHidden
        )
        #expect(hostedActions == [.assistant, .workspaces, .pullRequests, .connections, .settings])
        #expect(hostedActions.map { HomeActionTiles.title(for: $0, assistant: hostedAssistant) } == [
            "Assistant",
            "Workspaces",
            "Pull Requests",
            "Connections",
            "Settings"
        ])

        let nonDuoAssistant = WorkspaceActionLauncher.assistantTile(canUseAssistant: true, isHosted: false, usesVerticalBar: false)
        let nonDuoHidden = WorkspaceActionLauncher.resolvedHiddenActions([], usesVerticalBar: false)
        let nonDuoActions = HomeActionTiles.visibleActions(
            allowsWorkspaceCreation: true,
            assistant: nonDuoAssistant,
            showsWorkspaceList: true,
            showsPullRequests: true,
            hiddenActions: nonDuoHidden
        )
        #expect(nonDuoActions == [.workspace, .assistant, .workspaces, .pullRequests, .connections, .appearance, .settings])
        #expect(HomeActionTiles.title(for: .assistant, assistant: nonDuoAssistant) == "Chat With\nAssistant")
        #expect(WorkspaceActionLauncher.assistantTile(canUseAssistant: false, isHosted: false, usesVerticalBar: true) == .hidden)
    }
}
