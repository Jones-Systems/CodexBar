import Commander
import Foundation
import JavaScriptCore
import Testing
@testable import CodexBarCLI

struct CLIServeWebUITests {
    private var html: String {
        String(bytes: CLIServeWebUI.response().body, encoding: .utf8) ?? ""
    }

    @Test
    func `web ui renders account cards in titled groups for multi account providers`() {
        let html = self.html
        // Multi-account providers render one card per account inside a titled
        // vertical group; identity falls back to the slot label when redacted.
        #expect(html.contains("function renderAccountCard(provider, account)"))
        #expect(html.contains("account.identity?.accountEmail || account.label"))
        #expect(html.contains("provider.accountsError"))
        #expect(html.contains("group-title"))
    }

    @Test
    func `web ui embeds provider icon urls and serves embedded svgs`() {
        let html = self.html
        // The placeholder must be substituted at render time with a JSON map.
        #expect(!html.contains("__PROVIDER_ICON_URLS__"))
        #expect(html.contains("/icons/ProviderIcon-claude.svg"))
        #expect(CLIServeWebUI.iconResponse(name: "ProviderIcon-claude") != nil)
        #expect(CLIServeWebUI.iconResponse(name: "ProviderIcon-nonexistent") == nil)
        #expect(CLIServeWebUI.iconResponse(name: "../etc/passwd") == nil)
    }

    @Test
    func `web ui renders account windows alongside an error note`() {
        let html = self.html
        let errorAppend = "card.append(node(\"p\", \"error-message\", account.error));"
        #expect(html.contains(errorAppend))
        #expect(!html.contains(errorAppend + "\n            return card;"))
        #expect(html.contains(
            "for (const window of visibleWindows(account.windows)) windows.append(renderWindow(window))"))
    }

    @Test
    func `web ui skips windows the snapshot marks idle`() {
        let html = self.html
        // The producer decides which lanes are idle, so the page must not repeat any
        // provider-specific rule. It filters on the generic flag and nothing else.
        #expect(html.contains("function visibleWindows(windows)"))
        #expect(html.contains("w.idle !== true"))
        #expect(html.contains("for (const window of visibleWindows(provider.windows))"))
        #expect(html.contains("for (const window of visibleWindows(account.windows))"))
        #expect(html.contains("worstWindowLevel(visibleWindows(account.windows))"))
    }

    @Test
    func `web ui keeps ambient windows when no accounts are present`() {
        let html = self.html
        #expect(html.contains("Array.isArray(provider.accounts)"))
        #expect(html.contains("renderWindow(window)"))
    }

    @Test
    func `web ui renders daily spend charts from cost history`() {
        let html = self.html
        // Chart data rides /cost daily buckets keyed by provider; rendering is
        // skipped for zero-spend or single-day histories, and a /cost failure
        // must never block the snapshot render.
        #expect(html.contains("function renderCostChart(history)"))
        #expect(html.contains("refreshCostHistory(headers)"))
        #expect(html.contains("state.costHistories[provider.id]"))
        #expect(html.contains("fetch(\"/cost\""))
        #expect(html.contains("provider.cost?.incomplete === true"))
    }

    @Test
    func `daily spend chart does not show an unknown cost as zero dollars`() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        function element(tag) {
          return {
            tag, children: [], classList: { add() {} }, setAttribute() {},
            append(...items) { this.children.push(...items); }
          };
        }
        const document = { createElement: element, createElementNS: (_, tag) => element(tag) };
        const state = { costHistories: {} };
        const daily = [
          { date: "2026-07-01", totalCost: 2 }, { date: "2026-07-02" }, { date: "2026-07-03", totalCost: 0 }
        ];
        const fetch = () => Promise.resolve({
          ok: true, json: () => Promise.resolve([{ provider: "codex", daily }])
        });
        """)
        for name in ["function finiteNumber", "function dollars", "function node", "function renderCostChart"] {
            try context.evaluateScript(self.pageFunction(name))
        }
        try context.evaluateScript(self.pageFunction("async function refreshCostHistory") + "refreshCostHistory({});")
        let texts = context.evaluateScript("""
        const [chart, caption] = renderCostChart(state.costHistories.codex).children;
        [...chart.children.map(bar => bar.children[0]), ...caption.children].map(item => item.textContent);
        """)?.toArray() as? [String]
        let two = context.evaluateScript("dollars(2)")?.toString() ?? ""
        let zero = context.evaluateScript("dollars(0)")?.toString() ?? ""

        #expect(context.exception == nil)
        #expect(texts == [
            "2026-07-01 · \(two)",
            "2026-07-02 · unknown",
            "2026-07-03 · \(zero)",
            "Daily spend · 3d · 1d unknown",
            "peak \(two)",
        ])
    }

    private func pageFunction(_ start: String) throws -> String {
        let html = self.html
        let from = try #require(html.range(of: "\n    \(start)("))
        let to = try #require(html.range(of: "\n    }\n", range: from.upperBound..<html.endIndex))
        return String(html[from.lowerBound..<to.upperBound])
    }

    @Test
    func `web ui progressively paints cached shell and provider snapshots`() {
        let html = self.html
        #expect(html.contains("codexbar.lastSnapshot"))
        #expect(html.contains("/dashboard/v1/snapshot?detail=shell"))
        #expect(html.contains("card pending"))
        #expect(html.contains("Promise.allSettled"))
        #expect(html.contains("encodeURIComponent(provider.id)"))
    }

    @Test
    func `serve identity flag decodes like the dashboard command`() {
        #expect(CodexBarCLI.decodeDashboardIdentityMode(
            from: ParsedValues(positional: [], options: [:], flags: [])) == .full)
        #expect(CodexBarCLI.decodeDashboardIdentityMode(
            from: ParsedValues(positional: [], options: ["identity": ["redacted"]], flags: [])) == .redacted)
        #expect(CodexBarCLI.decodeDashboardIdentityMode(
            from: ParsedValues(positional: [], options: ["identity": ["full"]], flags: [])) == .full)
        #expect(CodexBarCLI.decodeDashboardIdentityMode(
            from: ParsedValues(positional: [], options: ["identity": ["nope"]], flags: [])) == nil)
    }
}
