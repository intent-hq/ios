import Foundation
@testable import Intent
import Testing

extension ModelsTests {
    // MARK: - SpecialistInfo wire decoding (specialist.list)

    @Test func specialistInfoWireDecodesResolvedFields() throws {
        let info = SpecialistInfo(wire: [
            "id": "implementor",
            "name": "Implementor",
            "description": "Implements tasks",
            "prompt": "You are an implementor.",
            "resolvedModel": "sonnet4.5",
            "resolvedProvider": "auggie"
        ])
        let specialist = try #require(info)
        #expect(specialist.id == "implementor")
        #expect(specialist.resolvedModel == "sonnet4.5")
        #expect(specialist.resolvedProvider == "auggie")
        #expect(specialist.hidden == false)
    }

    @Test func specialistInfoWireDecodesOmittedResolvedFields() throws {
        let info = SpecialistInfo(wire: [
            "id": "implementor",
            "name": "Implementor",
            "description": "Implements tasks",
            "modelTier": "balanced"
        ])
        let specialist = try #require(info)
        #expect(specialist.resolvedModel == nil)
        #expect(specialist.resolvedProvider == nil)
        #expect(specialist.hidden == false)
    }

    @Test func specialistInfoWireDecodesHiddenTrue() throws {
        let info = SpecialistInfo(wire: [
            "id": "chief-of-staff",
            "name": "Chief of Staff",
            "description": "Chief workspace specialist",
            "hidden": true
        ])
        let specialist = try #require(info)
        #expect(specialist.hidden == true)
    }

    @Test func specialistInfoWireDecodesHiddenFalse() throws {
        let info = SpecialistInfo(wire: [
            "id": "verifier",
            "name": "Verifier",
            "description": "Verifies work",
            "hidden": false
        ])
        let specialist = try #require(info)
        #expect(specialist.hidden == false)
    }

    @Test func specialistInfoNormalizesLegacyAssistantLabels() throws {
        let specialist = try #require(SpecialistInfo(wire: [
            "id": "chief-of-staff",
            "name": "Chief of staff",
            "description": "Your Chief of Staff across workspaces.",
            "hidden": true
        ]))
        #expect(specialist.id == "chief-of-staff")
        #expect(specialist.name == "Assistant")
        #expect(specialist.description == "Your Assistant across workspaces.")
        #expect(specialist.hidden)
    }

    @Test func specialistInfoWireRejectsMissingRequiredFields() {
        #expect(SpecialistInfo(wire: ["id": "x", "name": "X"]) == nil)
    }

    @Test func specialistInfoWireDecodesPickerMetadata() throws {
        let info = SpecialistInfo(wire: [
            "id": "spec-writer",
            "name": "Coordinator",
            "description": "Plans work",
            "role": "orchestrator",
            "teamAgents": ["implementor", "verifier"],
            "icon": "coordinator"
        ])
        let specialist = try #require(info)
        #expect(specialist.role == "orchestrator")
        #expect(specialist.teamAgents == ["implementor", "verifier"])
        #expect(specialist.icon == "coordinator")
    }

    @Test func specialistInfoWireDecodesOmittedPickerMetadataAsNil() throws {
        let info = SpecialistInfo(wire: [
            "id": "ui-designer",
            "name": "UI Designer",
            "description": "Designs UIs"
        ])
        let specialist = try #require(info)
        #expect(specialist.role == nil)
        #expect(!specialist.hasReportedTeamAgents)
        #expect(specialist.icon == nil)
    }

    @Test func pickableDropsHiddenSpecialists() {
        let specialists = [
            SpecialistInfo(id: "spec-writer", name: "Coordinator", description: "Plans"),
            SpecialistInfo(id: "chief-of-staff", name: "Chief of Staff", description: "Chief", hidden: true),
            SpecialistInfo(id: "implementor", name: "Implementor", description: "Implements", hidden: false)
        ]
        #expect(specialists.pickable.map(\.id) == ["spec-writer", "implementor"])
    }

    @Test func modalPickableDropsHiddenAndInternalSpecialists() {
        let specialists = [
            SpecialistInfo(id: "spec-writer", name: "Coordinator", description: "Plans", role: "orchestrator"),
            SpecialistInfo(id: "chief-of-staff", name: "Chief of Staff", description: "Chief", hidden: true),
            SpecialistInfo(id: "implementor", name: "Implementor", description: "Implements", role: "internal"),
            SpecialistInfo(id: "verifier", name: "Verifier", description: "Verifies", role: "internal"),
            SpecialistInfo(id: "ui-designer", name: "UI Designer", description: "Designs")
        ]
        #expect(specialists.modalPickable.map(\.id) == ["spec-writer", "ui-designer"])
    }

    @Test func orchestratorResolvesFirstOrchestratorByIdOrder() {
        let specialists = [
            SpecialistInfo(id: "z-orchestrator", name: "Z", description: "Z", role: "orchestrator"),
            SpecialistInfo(id: "implementor", name: "Implementor", description: "Implements", role: "internal"),
            SpecialistInfo(id: "spec-writer", name: "Coordinator", description: "Plans", role: "orchestrator")
        ]
        #expect(specialists.orchestrator?.id == "spec-writer")
    }

    @Test func orchestratorIsNilWithoutOrchestratorRole() {
        let specialists = [
            SpecialistInfo(id: "spec-writer", name: "Coordinator", description: "Plans"),
            SpecialistInfo(id: "implementor", name: "Implementor", description: "Implements", role: "internal")
        ]
        #expect(specialists.orchestrator == nil)
        #expect([SpecialistInfo]().orchestrator == nil)
    }
}

extension ModelsTests {
    // MARK: - TaskDisplayStatus (PROTOCOL §5.4 task-status vocabulary)

    @Test func taskDisplayStatusParsesFullVocabulary() {
        #expect(TaskDisplayStatus(wire: "not_started") == .notStarted)
        #expect(TaskDisplayStatus(wire: "waiting") == .waiting)
        #expect(TaskDisplayStatus(wire: "discussion_needed") == .discussionNeeded)
        #expect(TaskDisplayStatus(wire: "blocked") == .blocked)
        #expect(TaskDisplayStatus(wire: "in_progress") == .inProgress)
        #expect(TaskDisplayStatus(wire: "review_required") == .reviewRequired)
        #expect(TaskDisplayStatus(wire: "complete") == .complete)
        #expect(TaskDisplayStatus(wire: "cancelled") == .cancelled)
    }

    @Test func taskDisplayStatusNormalizesLegacyCheckboxWords() {
        #expect(TaskDisplayStatus(wire: "todo") == .notStarted)
        #expect(TaskDisplayStatus(wire: "in-progress") == .inProgress)
        #expect(TaskDisplayStatus(wire: "done") == .complete)
    }

    @Test func taskDisplayStatusUnknownFallback() {
        #expect(TaskDisplayStatus(wire: "some_future_status") == .unknown)
        #expect(TaskDisplayStatus(wire: "") == .unknown)
    }

    @Test func blockedIsDistinctFromUnknown() {
        let blocked = TaskDisplayStatus(wire: "blocked")
        let unknown = TaskDisplayStatus(wire: "mystery")
        #expect(blocked != unknown)
        #expect(blocked.emoji != unknown.emoji)
        #expect(blocked.label == "Blocked")
        #expect(blocked.needsAttention == true)
        #expect(unknown.needsAttention == false)
    }

    @Test func discussionNeededNeedsAttention() {
        let status = TaskDisplayStatus(wire: "discussion_needed")
        #expect(status == .discussionNeeded)
        #expect(status.needsAttention == true)
        #expect(status.emoji != TaskDisplayStatus.unknown.emoji)
    }

    @Test func nonAttentionStatusesDoNotNeedAttention() {
        for wire in ["not_started", "waiting", "in_progress", "review_required", "complete", "cancelled"] {
            #expect(TaskDisplayStatus(wire: wire).needsAttention == false)
        }
    }

    @Test func noteExposesTaskDisplayStatus() {
        let blockedNote = Note.parseNote([
            "id": "note-1",
            "title": "Task note",
            "metadata": ["task": ["status": "blocked"] as [String: Any]] as [String: Any]
        ])
        #expect(blockedNote?.taskStatus == "blocked")
        #expect(blockedNote?.taskDisplayStatus == .blocked)

        let plainNote = Note.parseNote(["id": "note-2", "title": "Plain"])
        #expect(plainNote?.taskStatus == nil)
        #expect(plainNote?.taskDisplayStatus == nil)
    }

    @Test func noteParsesExtendedTaskMetadata() {
        let note = Note.parseNote([
            "id": "t1",
            "title": "Task",
            "metadata": [
                "task": [
                    "status": "in_progress",
                    "assignedAgentIds": ["agent-1", "agent-2"],
                    "dependsOn": ["dep-a", "dep-b"],
                    "conflictsWith": ["conf-c"],
                    "unmetDependsOn": ["dep-b"],
                    "estimatedEffort": "2h"
                ] as [String: Any]
            ] as [String: Any]
        ])
        #expect(note?.taskStatus == "in_progress")
        #expect(note?.assignedAgentIds == ["agent-1", "agent-2"])
        #expect(note?.dependsOn == ["dep-a", "dep-b"])
        #expect(note?.conflictsWith == ["conf-c"])
        #expect(note?.unmetDependsOn == ["dep-b"])
        #expect(note?.estimatedEffort == "2h")
    }

    @Test func noteTaskMetadataDefaultsWhenOmitted() {
        let taskNote = Note.parseNote([
            "id": "t1",
            "title": "Task",
            "metadata": ["task": ["status": "not_started"] as [String: Any]] as [String: Any]
        ])
        #expect(taskNote?.assignedAgentIds.isEmpty == true)
        #expect(taskNote?.dependsOn.isEmpty == true)
        #expect(taskNote?.conflictsWith.isEmpty == true)
        #expect(taskNote?.unmetDependsOn.isEmpty == true)
        #expect(taskNote?.estimatedEffort == nil)

        let plainNote = Note.parseNote(["id": "note-2", "title": "Plain"])
        #expect(plainNote?.assignedAgentIds.isEmpty == true)
        #expect(plainNote?.dependsOn.isEmpty == true)
        #expect(plainNote?.conflictsWith.isEmpty == true)
        #expect(plainNote?.unmetDependsOn.isEmpty == true)
        #expect(plainNote?.estimatedEffort == nil)
    }

    @Test func noteCopiesPreserveTaskMetadata() {
        let note = Note.parseNote([
            "id": "t1",
            "title": "Task",
            "metadata": [
                "task": [
                    "status": "in_progress",
                    "assignedAgentIds": ["agent-1"],
                    "dependsOn": ["dep-a"],
                    "conflictsWith": ["conf-c"],
                    "unmetDependsOn": ["dep-a"],
                    "estimatedEffort": "30m"
                ] as [String: Any]
            ] as [String: Any]
        ])

        let edited = note?.withContent("new content")
        #expect(edited?.content == "new content")
        #expect(edited?.assignedAgentIds == ["agent-1"])
        #expect(edited?.dependsOn == ["dep-a"])
        #expect(edited?.conflictsWith == ["conf-c"])
        #expect(edited?.unmetDependsOn == ["dep-a"])
        #expect(edited?.estimatedEffort == "30m")

        let restatused = note?.withTaskStatus("complete")
        #expect(restatused?.taskStatus == "complete")
        #expect(restatused?.assignedAgentIds == ["agent-1"])
        #expect(restatused?.dependsOn == ["dep-a"])
        #expect(restatused?.conflictsWith == ["conf-c"])
        #expect(restatused?.unmetDependsOn == ["dep-a"])
        #expect(restatused?.estimatedEffort == "30m")
    }

    // MARK: - Slim note.list projection (PROTOCOL §5.2 projection: "slim")

    @Test func noteParsesSlimProjectionFields() {
        let note = Note.parseNote([
            "id": "n1",
            "title": "Slim",
            "contentPreview": "First 500 chars…",
            "contentLength": 12_345
        ])
        #expect(note?.content.isEmpty == true)
        #expect(note?.contentPreview == "First 500 chars…")
        #expect(note?.contentLength == 12_345)
        #expect(note?.isContentStale == true)
    }

    @Test func fullRowsAndEmptyNotesAreNeverContentStale() {
        let full = Note.parseNote(["id": "n1", "title": "Full", "content": "body"])
        #expect(full?.contentPreview == nil)
        #expect(full?.contentLength == nil)
        #expect(full?.isContentStale == false)

        let empty = Note.parseNote([
            "id": "n2",
            "title": "Empty",
            "contentPreview": "",
            "contentLength": 0
        ])
        #expect(empty?.isContentStale == false)
    }

    @Test func slimRowPreviewFallsBackToContentPreview() {
        let slim = Note.parseNote([
            "id": "n1",
            "title": "Slim",
            "contentPreview": "# Heading\n- [ ] task line",
            "contentLength": 400
        ])
        #expect(slim?.preview == "Heading")

        let full = Note.parseNote([
            "id": "n2",
            "title": "Full",
            "content": "Full body first line"
        ])
        #expect(full?.preview == "Full body first line")
    }

    @Test func noteCopiesPreserveSlimProjectionFields() {
        let slim = Note.parseNote([
            "id": "n1",
            "title": "Slim task",
            "contentPreview": "preview",
            "contentLength": 900,
            "metadata": ["task": ["status": "not_started"] as [String: Any]] as [String: Any]
        ])
        let hydrated = slim?.withContent("full body")
        #expect(hydrated?.contentPreview == "preview")
        #expect(hydrated?.contentLength == 900)
        #expect(hydrated?.isContentStale == false)

        let restatused = slim?.withTaskStatus("complete")
        #expect(restatused?.contentPreview == "preview")
        #expect(restatused?.contentLength == 900)
    }

    @Test func notePreviewSkipsInlineVisualFencesAndLabelsVisualOnlyNotes() {
        let visualOnly = Note.parseNote([
            "id": "n1",
            "title": "Visual",
            "content": "```ws-block:html\n<style>.card { padding: 8px; }</style>\n<div>Chart</div>\n```"
        ])
        #expect(visualOnly?.preview == "Interactive visual")

        let truncatedSlim = Note.parseNote([
            "id": "n2",
            "title": "Slim Visual",
            "contentPreview": "````ws-block:html\r\n<style>\r\n.bar { width: 50%; }",
            "contentLength": 1_200
        ])
        #expect(truncatedSlim?.preview == "Interactive visual")

        let visualBeforeProse = Note.parseNote([
            "id": "n3",
            "title": "Report",
            "content": "~~~ws-block:html\n<div>Chart</div>\n~~~\n\nKey takeaway below."
        ])
        #expect(visualBeforeProse?.preview == "Key takeaway below.")

        let proseBeforeVisual = Note.parseNote([
            "id": "n4",
            "title": "Plan",
            "content": "# Sync Strategy\n\n```ws-block:html\n<div>Chart</div>\n```"
        ])
        #expect(proseBeforeVisual?.preview == "Sync Strategy")
    }
}
