import Foundation
import Testing
@testable import ZvodCore

@Suite struct SourceDisconnectTests {
    typealias B = LebaseConfig.SourceBinding

    let slack = B(name: "claude.ai Slack", role: "chats", spheres: ["work"],
                  routes: [.init(id: "r1", match: "#web-dev, #code-review-requests", sphere: "work"), .init(id: "r2", match: "особисті", sphere: nil)])

    @Test func foreignConnectorOnlyDisabled() {
        let srv = McpServer(name: "claude.ai Slack", target: "https://mcp.slack.com", status: .connected)
        let d = SourceDisconnect.plan(name: srv.name, server: srv, binding: slack, hasSecret: false)
        #expect(d.kind == .foreign)
        #expect(!d.removesMcp && !d.deleteSecret && d.needsConfirm)
        #expect(d.title == "Slack")
        #expect(d.revokeURL != nil)
        var c = LebaseConfig(sources: [slack, B(name: "gmail", role: "mail")])
        d.apply(&c)
        let b = c.sources.first { $0.name == srv.name }!
        #expect(!b.enabled && b.routes == nil && b.spheres.isEmpty)
        #expect(c.sources.count == 2)
        d.restore(&c)
        #expect(c.sources.first { $0.name == srv.name } == slack)
    }

    @Test func foreignWithoutBindingGetsDisabledRecord() {
        let srv = McpServer(name: "plugin:productivity:linear", target: "x", status: .connected)
        let d = SourceDisconnect.plan(name: srv.name, server: srv, binding: nil, hasSecret: false)
        #expect(d.kind == .foreign)
        var c = LebaseConfig()
        d.apply(&c)
        #expect(c.sources == [B(name: srv.name, role: "tasks", enabled: false)])
    }

    @Test func ownMcpRemovedWithSecret() {
        let b = B(name: "my-crm", role: "tasks", custom: true)
        let d = SourceDisconnect.plan(name: "my-crm", binding: b, hasSecret: true)
        #expect(d.kind == .ownMcp && d.removesMcp && d.deleteSecret)
        #expect(d.removeArgs == ["mcp", "remove", "--scope", "user", "my-crm"])
        #expect(d.doneText == "my-crm відʼєднано · токен видалено")
        #expect(d.lines { $0 }.contains("Токен видалю з Keychain; MCP-сервер прибираю з конфігу агента."))
        var c = LebaseConfig(sources: [b, B(name: "gmail", role: "mail")])
        d.apply(&c)
        #expect(c.sources.map(\.name) == ["gmail"])
    }

    @Test func ownMcpRecognisedByWrappedCommand() {
        let srv = McpServer(name: "acme", target: "/bin/sh -c export T=\"$(security find-generic-password -s app.lebase.acme -a lebase -w)\"; exec npx acme", status: .connected)
        #expect(SourceDisconnect.plan(name: "acme", server: srv, binding: nil, hasSecret: false).kind == .ownMcp)
        let plain = McpServer(name: "github", target: "npx github-mcp", status: .connected)
        #expect(SourceDisconnect.plan(name: "github", server: plain, binding: nil, hasSecret: false).kind == .foreign)
    }

    @Test func folderNoConfirm() {
        let b = B(name: "folder:~/Documents/acme-docs", role: "notes")
        let d = SourceDisconnect.plan(name: b.name, binding: b, hasSecret: true)
        #expect(d.kind == .folder && !d.needsConfirm && !d.deleteSecret && !d.removesMcp)
        #expect(d.title == "Папка ~/Documents/acme-docs")
        var c = LebaseConfig(sources: [b])
        d.apply(&c)
        #expect(c.sources.isEmpty)
        d.restore(&c)
        #expect(c.sources == [b])
    }

    @Test func linesListReadsAndLinks() {
        let d = SourceDisconnect.plan(name: slack.name, title: "Slack ACME", binding: slack, hasSecret: false)
        let l = d.lines { $0 == "work" ? "Робота" : $0 }
        #expect(d.confirmTitle == "Відʼєднати Slack ACME?")
        #expect(l.first == "Збір більше не читає #web-dev, #code-review-requests, особисті — нове звідти не прийде.")
        #expect(l.last == "Прив’язки до сфер (Робота: #web-dev, #code-review-requests, решта) забуваю.")
        let bare = SourceDisconnect.plan(name: "gmail", binding: nil, hasSecret: false)
        #expect(bare.lines { $0 }.first == "Збір більше не читає gmail — нове звідти не прийде.")
        #expect(bare.lines { $0 }.count == 3)
    }
}

@Suite struct McpCommandSecretTests {
    @Test func flagWithValue() {
        let s = McpCommandSecret.split("npx -y @acme/crm-mcp --token sk_live_123")
        #expect(s == .init(command: "npx -y @acme/crm-mcp --token \"$LEBASE_TOKEN\"", env: "LEBASE_TOKEN", secret: "sk_live_123"))
    }

    @Test func flagEquals() {
        let s = McpCommandSecret.split("crm-mcp --api-key='abc' --verbose")
        #expect(s?.command == "crm-mcp --api-key=\"$LEBASE_TOKEN\" --verbose")
        #expect(s?.secret == "abc")
    }

    @Test func envPrefix() {
        let s = McpCommandSecret.split("DEBUG=1 ACME_API_KEY=xyz npx acme")
        #expect(s == .init(command: "DEBUG=1 npx acme", env: "ACME_API_KEY", secret: "xyz"))
    }

    @Test func placeholdersAndNone() {
        #expect(McpCommandSecret.split("npx -y @acme/crm-mcp --token …") == nil)
        #expect(McpCommandSecret.split("npx x --token <token>") == nil)
        #expect(McpCommandSecret.split("npx x --token $TOKEN") == nil)
        #expect(McpCommandSecret.split("npx x --token --verbose") == nil)
        #expect(McpCommandSecret.split("npx -y @modelcontextprotocol/server-github") == nil)
    }

    @Test func transportAndName() {
        #expect(McpCommandSecret.transport(forURL: "https://mcp.acme.com/sse") == "sse")
        #expect(McpCommandSecret.transport(forURL: "https://mcp.acme.com/mcp") == "http")
        #expect(McpCommandSecret.serverName(" Мій CRM ") == "мій-crm")
    }
}

/// SET-03c (24.11): «Також відкликати доступ у <сервіс>» — свій сервер відомого сервісу і claude.ai; інакше галочки немає.
@Suite struct SourceRevokeTests {
    @Test func ownKnownServiceGetsRevokePage() {
        let d = SourceDisconnect.plan(name: "slack-acme", title: "Slack ACME", binding: nil, hasSecret: true)
        #expect(d.kind == .ownMcp)
        #expect(d.revokeLabel == "Також відкликати доступ у Slack (відкрию сторінку застосунків)")
        #expect(d.revokeURL == "https://slack.com/apps/manage")
    }

    @Test func unknownOwnAndFolderHaveNone() {
        #expect(SourceDisconnect.plan(name: "my-crm", binding: nil, hasSecret: true).revokeLabel == nil)
        #expect(SourceDisconnect.plan(name: "folder:~/notes", binding: nil, hasSecret: false).revokeLabel == nil)
    }

    @Test func claudeConnector() {
        let d = SourceDisconnect.plan(name: "claude.ai Notion", binding: nil, hasSecret: false)
        #expect(d.revokeURL == "https://claude.ai/settings/connectors")
        #expect(d.revokeLabel == "Також відкликати доступ у Claude (відкрию сторінку конекторів)")
    }
}
