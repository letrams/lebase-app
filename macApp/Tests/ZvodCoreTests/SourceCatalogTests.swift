import Foundation
import Testing
@testable import ZvodCore

@Suite struct SourceCatalogTests {
    @Test func catalog() {
        #expect(SourceRole.all.allSatisfy { SourceCatalog.items[$0.id] != nil && SourceCatalog.roleNote[$0.id] != nil })
        let servers = [McpServer(name: "claude.ai Granola", target: "x", status: .connected), McpServer(name: "plugin:productivity:linear", target: "y", status: .needsAuth)]
        let granola = SourceCatalog.items["meetings"]!.first!
        #expect(granola.isConnected(in: servers))
        #expect(!SourceCatalog.items["tasks"]!.first { $0.name == "Linear" }!.isConnected(in: servers))
        #expect(SourceCatalog.search("teams").first?.role == "chats")
    }
}
