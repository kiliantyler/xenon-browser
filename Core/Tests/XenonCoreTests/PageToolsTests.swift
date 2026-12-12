import Testing
import WebKit
@testable import XenonCore

/// The page tools are scripts, so they are run in a page.
@MainActor @Suite("Page tools")
struct PageToolsTests {
    private final class Loading: NSObject, WKNavigationDelegate {
        var finished: CheckedContinuation<Void, Never>?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished?.resume()
            finished = nil
        }
    }

    private func page(_ html: String) async -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let loading = Loading()
        view.navigationDelegate = loading
        await withCheckedContinuation {
            loading.finished = $0
            view.loadHTMLString(html, baseURL: nil)
        }
        return view
    }

    @discardableResult
    private func run(_ script: String, in view: WKWebView, with arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript("return " + script, arguments: arguments, contentWorld: .defaultClient)
    }

    @Test func theReaderShowsAnArticleSplitAcrossBlocksWithItsHeadlineAndWithoutWhatHangsAroundIt() async throws {
        let prose = "A sentence of the story, long enough to count, with a comma or two, and a little more after. "
        let view = await page("""
        <title>The Site</title><header><h1>The headline</h1>
        <div class="byline"><time>Today</time><button>Save</button><span class="byline-name">A. Writer</span></div>
        </header>
        <nav><a href="/">Home</a> <a href="/news">News</a></nav>
        <main><div><p>First part. \(prose)</p><div class="share-bar"><a href="/x">Share this story</a></div>
        <p>\(prose)</p></div>
        <div><p>Second part. \(prose)</p><p>\(prose)</p>
        <ul class="more"><li><a href="/a">Another story to read</a></li><li><a href="/b">One more story</a></li></ul>
        </div></main>
        """)
        #expect(try await run(PageTools.reader, in: view) as? Bool == true)
        let shown = try #require(try await run("document.body.innerText", in: view) as? String)
        for kept in ["The headline", "A. Writer", "First part.", "Second part."] { #expect(shown.contains(kept)) }
        for gone in ["Share this story", "Another story to read", "Home", "Save"] { #expect(!shown.contains(gone)) }
    }

    @Test func aDarkPageTurnsEachPictureBackOnceHoweverItStands() async throws {
        let red = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='90' height='60'%3E"
            + "%3Crect width='90' height='60' fill='red'/%3E%3C/svg%3E"
        let view = await page("""
        <style>div{width:90px;height:60px} .photo{background-image:url("\(red)")} #plain{filter:grayscale(1)}</style>
        <p id="text">Words</p>
        <img id="plain" src="\(red)">
        <picture><img id="pictured" src="\(red)"></picture>
        <div id="inline" style="background-image:url(&quot;\(red)&quot;)"></div>
        <div id="sheet" class="photo"><img id="within" src="\(red)"></div>
        <div id="icon" class="photo" style="width:16px;height:16px"></div>
        <div id="ground" class="photo" style="width:auto;height:auto">\(String(repeating: "Words of a page. ", count: 12))</div>
        <iframe id="formFrame"></iframe>
        <iframe id="videoFrame" allowfullscreen></iframe>
        """)
        // How often each is turned: by itself and by everything it stands in. Twice is the right way round.
        let turns = """
        Object.fromEntries([...document.querySelectorAll('[id]')].map(e => {
          let turned = 0;
          for (let box = e; box; box = box.parentElement) if (getComputedStyle(box).filter !== 'none') turned++;
          return [e.id, turned];
        }))
        """
        #expect(try await run(PageTools.darkPage(onlyIfBright: true), in: view) as? Bool == true)
        #expect(try await run(turns, in: view) as? [String: Int] == [
            "text": 1, "plain": 2, "pictured": 2, "inline": 2, "sheet": 2, "within": 2, "icon": 1, "ground": 1,
            "formFrame": 1, "videoFrame": 2,
        ])
        // A picture the page adds later is turned back as well.
        try await run("document.body.insertAdjacentHTML('beforeend', '<div id=late class=photo></div>')", in: view)
        #expect(try await run(turns, in: view) as? [String: Int] == [
            "text": 1, "plain": 2, "pictured": 2, "inline": 2, "sheet": 2, "within": 2, "icon": 1, "ground": 1,
            "formFrame": 1, "videoFrame": 2, "late": 2,
        ])
        // Turned off, the page is as it was, with the filter it gave its own picture.
        #expect(try await run(PageTools.darkPage(onlyIfBright: false), in: view) as? Bool == false)
        #expect(try await run(turns, in: view) as? [String: Int] == [
            "text": 0, "plain": 1, "pictured": 0, "inline": 0, "sheet": 0, "within": 0, "icon": 0, "ground": 0,
            "formFrame": 0, "videoFrame": 0, "late": 0,
        ])
        // A box that has stopped being a picture turns with the page the next time.
        try await run("document.getElementById('inline').style.backgroundImage = 'none'", in: view)
        #expect(try await run(PageTools.darkPage(onlyIfBright: false), in: view) as? Bool == true)
        #expect(try await run("(\(turns)).inline", in: view) as? Int == 1)
    }

    @Test func translationCoversAllOfAPageAndWhatItAddsUntilItEnds() async throws {
        let view = await page("<p>first</p>" + String(repeating: "<p>middle</p>", count: 1600) + "<p>last</p>")
        // Stands in for the translator: the text in capitals.
        func translate() async throws {
            while let texts = try await run(PageTools.textsToTranslate, in: view) as? [[String]], !texts.isEmpty {
                try await run(PageTools.putTranslations, in: view,
                              with: ["answers": texts.map { [$0[0], $0[1].uppercased()] }])
            }
        }
        let paragraph = { (which: String) in "document.querySelector('p:\(which)').textContent" }
        // A batch never answered, as when translation is cut short, is handed out again.
        let unanswered = try await run(PageTools.textsToTranslate, in: view) as? [[String]]
        #expect(try await run(PageTools.textsToTranslate, in: view) as? [[String]] == unanswered)
        try await translate()
        #expect(try await run(paragraph("first-child"), in: view) as? String == "FIRST")
        #expect(try await run(paragraph("last-child"), in: view) as? String == "LAST")

        try await run("document.body.insertAdjacentHTML('beforeend', '<p>added</p>')", in: view)
        try await translate()
        #expect(try await run(paragraph("last-child"), in: view) as? String == "ADDED")

        let edit = "document.querySelector('p:first-child').firstChild.nodeValue"
        try await run(edit + " = 'second'", in: view)
        let delayed = try await run(PageTools.textsToTranslate, in: view) as? [[String]] ?? []
        #expect(delayed.map { $0[1] } == ["second"])
        try await run(edit + " = 'latest'", in: view)
        try await run(PageTools.putTranslations, in: view, with: ["answers": delayed.map { [$0[0], "SECOND"] }])
        #expect(try await run(edit, in: view) as? String == "latest")
        try await translate()
        #expect(try await run(edit, in: view) as? String == "LATEST")
        try await run("document.querySelector('p:last-child').firstChild.nodeValue = 'page edit'", in: view)
        try await run(PageTools.endTranslation, in: view)
        #expect(try await run(paragraph("first-child"), in: view) as? String == "latest")
        #expect(try await run(paragraph("last-child"), in: view) as? String == "page edit")
    }
}
