import Foundation
import Testing
@testable import ShibaPeek

struct CodexActivityParserTests {
    @Test func approvalTakesPriorityOverRunning() {
        let running = CodexActivityParser.activity(
            conversationID: "running",
            state: [
                "title": "Running",
                "threadRuntimeStatus": ["type": "active"],
                "requests": []
            ]
        )
        let approval = CodexActivityParser.activity(
            conversationID: "approval",
            state: [
                "title": "Approval",
                "threadRuntimeStatus": ["type": "active"],
                "requests": [[
                    "method": "item/commandExecution/requestApproval",
                    "id": 42
                ]]
            ]
        )

        #expect(running.status == .running)
        #expect(approval.status == .awaitingApproval)
    }

    @Test func allIdleProducesIdleStatus() {
        let idle = CodexActivityParser.activity(
            conversationID: "idle",
            state: [
                "title": "Idle",
                "threadRuntimeStatus": ["type": "idle"],
                "requests": []
            ]
        )

        #expect(idle.status == .idle)
    }

    @Test func completedUnreadThreadAwaitsReview() {
        let activity = CodexActivityParser.activity(
            conversationID: "unread",
            state: [
                "title": "Completed task",
                "threadRuntimeStatus": ["type": "idle"],
                "requests": [],
                "hasUnreadTurn": true,
                "updatedAt": 2_000
            ]
        )

        #expect(activity.status == .awaitingReview)
        #expect(activity.work == CodexWorkDetail(
            kind: .completed,
            text: "任务已完成，等待查看"
        ))
        #expect(activity.turnStartedAt == nil)
    }

    @Test func runningTakesPriorityOverUnreadFlag() {
        var state = TestFixtures.runningState(items: [])
        state["hasUnreadTurn"] = true

        let activity = CodexActivityParser.activity(
            conversationID: "running-unread",
            state: state
        )

        #expect(activity.status == .running)
    }

    @Test func userInputRequestBecomesAwaitingFeedback() {
        let activity = CodexActivityParser.activity(
            conversationID: "input",
            state: [
                "title": "Waiting for input",
                "threadRuntimeStatus": ["type": "active"],
                "requests": [[
                    "method": "item/tool/requestUserInput",
                    "id": 7
                ]]
            ]
        )

        #expect(activity.status == .awaitingFeedback)
        #expect(activity.work == CodexWorkDetail(
            kind: .userInput,
            text: "等待用户回答"
        ))
    }

    @Test func userInputRequestShowsQuestionTitle() {
        let activity = CodexActivityParser.activity(
            conversationID: "input-with-question",
            state: [
                "title": "Waiting for input",
                "threadRuntimeStatus": ["type": "active"],
                "requests": [[
                    "method": "item/tool/requestUserInput",
                    "id": 7,
                    "params": [
                        "questions": [[
                            "header": "体验选择",
                            "question": "如果机会只有一次，你最想体验哪一种？"
                        ]]
                    ]
                ]]
            ]
        )

        #expect(activity.work == CodexWorkDetail(
            kind: .userInput,
            text: "如果机会只有一次，你最想体验哪一种？"
        ))
    }

    @Test func nestedMCPElicitationShowsHumanFacingMessage() {
        let activity = CodexActivityParser.activity(
            conversationID: "mcp-elicitation",
            state: [
                "title": "测试 kicad mcp",
                "threadRuntimeStatus": ["type": "active"],
                "requests": [[
                    "method": "mcpServer/elicitation/request",
                    "id": 8,
                    "params": [
                        "server": [
                            "title": "Kicad"
                        ],
                        "request": [
                            "content": [
                                "message": "Allow the kicad MCP server to run tool \"get_project_info\"?"
                            ]
                        ]
                    ]
                ]]
            ]
        )

        #expect(activity.status == .awaitingFeedback)
        #expect(activity.work == CodexWorkDetail(
            kind: .userInput,
            text: "Allow the kicad MCP server to run tool \"get_project_info\"?"
        ))
    }

    @Test func approvalRequestShowsReasonAsTitle() {
        let activity = CodexActivityParser.activity(
            conversationID: "approval-with-reason",
            state: [
                "title": "Process inspection",
                "requests": [[
                    "method": "item/commandExecution/requestApproval",
                    "id": 9,
                    "params": [
                        "reason": "是否允许我读取当前系统的 top 进程和负载快照？",
                        "command": "top -l 1"
                    ]
                ]]
            ]
        )

        #expect(activity.status == .awaitingApproval)
        #expect(activity.work == CodexWorkDetail(
            kind: .approval,
            text: "是否允许我读取当前系统的 top 进程和负载快照？"
        ))
    }

    @Test func approvalWithoutTitleUsesGenericLabel() {
        for method in [
            "item/commandExecution/requestApproval",
            "item/fileChange/requestApproval",
            "item/permissions/requestApproval"
        ] {
            let activity = CodexActivityParser.activity(
                conversationID: method,
                state: [
                    "title": "Approval",
                    "requests": [["method": method, "id": 1]]
                ]
            )

            #expect(activity.work == CodexWorkDetail(
                kind: .approval,
                text: "等待审批"
            ))
        }
    }

    @Test func runningCommandIsShownAsThreadDetail() {
        let activity = CodexActivityParser.activity(
            conversationID: "command",
            state: TestFixtures.runningState(items: [
                [
                    "type": "agentMessage",
                    "phase": "commentary",
                    "text": "准备运行测试"
                ],
                [
                    "type": "commandExecution",
                    "status": "inProgress",
                    "command": "/bin/zsh -lc 'swift test'"
                ]
            ])
        )

        #expect(activity.work == CodexWorkDetail(
            kind: .command,
            text: "正在运行：/bin/zsh -lc 'swift test'"
        ))
        #expect(activity.turnStartedAt == Date(timeIntervalSince1970: 1))
    }

    @Test func latestReasoningSummaryIsUsedWhenNoToolIsRunning() {
        let activity = CodexActivityParser.activity(
            conversationID: "reasoning",
            state: TestFixtures.runningState(items: [[
                "type": "reasoning",
                "summary": [
                    "**Planning the implementation**",
                    "**Checking edge cases**"
                ]
            ]])
        )

        #expect(activity.work == CodexWorkDetail(
            kind: .reasoning,
            text: "Checking edge cases"
        ))
    }

    @Test func commentaryUsesLatestLineWithoutJoiningMarkdown() {
        let activity = CodexActivityParser.activity(
            conversationID: "commentary",
            state: TestFixtures.runningState(items: [[
                "type": "agentMessage",
                "phase": "commentary",
                "text": """
                ## 第一段内容
                - **第二段内容**包含[文档](https://example.com)
                """
            ]])
        )

        #expect(activity.work == CodexWorkDetail(
            kind: .commentary,
            text: "第二段内容包含文档"
        ))
    }
}
