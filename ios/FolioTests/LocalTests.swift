import XCTest
@testable import Folio

/// Tests for standalone mode: archive reading, OPDS parsing, sync merging and the on-device API.
final class LocalTests: XCTestCase {
    static let zipB64 = "UEsDBBQAAAAIAAAAIQCVeJszFwAAALwCAAAJAAAAaGVsbG8udHh080jNycnXUXDLz8nMV1TwGOWN8oYMDwBQSwMEFAAAAAAAAAAhALUBrw8LAAAACwAAAAcAAABhL2IudHh0c3RvcmVkIHRleHRQSwMEFAAAAAAAAAAhAOElXaECAAAAAgAAABAAAABwYWdlcy9wYWdlMTAuanBnMTBQSwMEFAAAAAAAAAAhAIVnB40BAAAAAQAAAA8AAABwYWdlcy9wYWdlOS5qcGc5UEsBAhQDFAAAAAgAAAAhAJV4mzMXAAAAvAIAAAkAAAAAAAAAAAAAAIABAAAAAGhlbGxvLnR4dFBLAQIUAxQAAAAAAAAAIQC1Aa8PCwAAAAsAAAAHAAAAAAAAAAAAAACAAT4AAABhL2IudHh0UEsBAhQDFAAAAAAAAAAhAOElXaECAAAAAgAAABAAAAAAAAAAAAAAAIABbgAAAHBhZ2VzL3BhZ2UxMC5qcGdQSwECFAMUAAAAAAAAACEAhWcHjQEAAAABAAAADwAAAAAAAAAAAAAAgAGeAAAAcGFnZXMvcGFnZTkuanBnUEsFBgAAAAAEAAQA5wAAAMwAAAAAAA=="
    static let epubB64 = "UEsDBBQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACABPt5BdHgvXyZkAAADdAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxVjcEKwjAQRH8l5Cpt9BqSFATPCn7Bmm41mOyGJJX696KHqreBmffGDEuK4oGlBiYrd/1WDs54pgaBsPw3YkmRqpVzIc1QQ9UECatuXnNGGtnPCanpz0yvEulMYW5TiFi/UUxzjF2GdrPyeNifzuoNILWe8yRFwjFA154ZrYScY/DQApNivOTaZfB3uOJmSVEqZ9SPX62/7gVQSwMEFAAAAAgAT7eQXax9cQTsAAAA6wEAABEAAABPRUJQUy9jb250ZW50Lm9wZpXRS27DIBCA4atYSF1VZYy7qBRhcoleAME4HhUwgkns3r6qHSdpV+2O1/8hhD4uMTQXLJWm1AslW3E0Olv3YU/YLDGk2ouROR8A5nmW5PMgp3KCrm3fYMqDuMevshVGR2TrLdstPnh36/O5hLX1DjBgxMQVlFQgjPbuwMQBzTtW1nCbatg9o6NNNGBlo4kxNuR7kexFNGPBYR3KZeQYRBPRk33hz4y9sDkHcpZpSrBuPy/fR3KZMhYmrBsCD6hTu8m4MLhR/R3+4XS/nKeu7f5Fwf3JNVPCDS84NORX2Kn9xsfFbm2vBVw/03wBUEsDBBQAAAAIAE+3kF1j5gVtlgAAANIAAAAPAAAAT0VCUFMvbmF2LnhodG1sbc5BDoIwEIXhqzQ1umQAV+AwiS48gRcoWClJoU0ZKdzeNJi4cf9/eQ8Nj1aso53mRhpmXwPEGLN4zlzooaiqCtbUSMLWPTfCSS1C+3db8+Z1I9l1ktBZQjsQKmGCfjWS9crQmSL72ofR4hrCsCiLoAghxX/AsczL3RxmVoEl3V0vTmr0F3HT1s4/DWkTJrUQwv4MkqMPUEsDBBQAAAAIAE+3kF1QmZyMYQAAAHIAAAAUAAAAT0VCUFMvdGV4dC9jaDEueGh0bWwljUEKhDAMAL+S0x4tng257Fm87AdSDRvBtqENiL8X7XmGGVRPB2Es20WoI32VzaXCkgWDjoRGM1eG9dhTlA1cBbycUgcM9tCfCjRhOLmBJPPrk2OzyUve/+rdCj0f3tcNUEsDBBQAAAAIAE+3kF36u1XgTwAAAFkAAAAVAAAAT0VCUFMvdGV4dC9jaCAyLnhodG1sJczBCYAwDADAVTKBof8QEFdwgRSLeUQba6S4vajfexxpbMaU63IzaeJJxaM0mHsl1MTkPAYIHJe0113OgOgVQgvkYgZN9nUgdCb8F/zKB1BLAQIUAxQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAAAAAAAAAAACAAQAAAABtaW1ldHlwZVBLAQIUAxQAAAAIAE+3kF0eC9fJmQAAAN0AAAAWAAAAAAAAAAAAAACAAToAAABNRVRBLUlORi9jb250YWluZXIueG1sUEsBAhQDFAAAAAgAT7eQXax9cQTsAAAA6wEAABEAAAAAAAAAAAAAAIABBwEAAE9FQlBTL2NvbnRlbnQub3BmUEsBAhQDFAAAAAgAT7eQXWPmBW2WAAAA0gAAAA8AAAAAAAAAAAAAAIABIgIAAE9FQlBTL25hdi54aHRtbFBLAQIUAxQAAAAIAE+3kF1QmZyMYQAAAHIAAAAUAAAAAAAAAAAAAACAAeUCAABPRUJQUy90ZXh0L2NoMS54aHRtbFBLAQIUAxQAAAAIAE+3kF36u1XgTwAAAFkAAAAVAAAAAAAAAAAAAACAAXgDAABPRUJQUy90ZXh0L2NoIDIueGh0bWxQSwUGAAAAAAYABgB7AQAA+gMAAAAA"

    func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: Zip

    func testZipReadsStoredAndDeflated() throws {
        let zip = try ZipReader(data: Data(base64Encoded: Self.zipB64)!)
        XCTAssertEqual(zip.entries.count, 4)
        XCTAssertEqual(zip.string("hello.txt"), String(repeating: "Hello, Folio! ", count: 50))
        XCTAssertEqual(zip.string("a/b.txt"), "stored text")
        XCTAssertEqual(zip.string("A/B.TXT"), "stored text", "falls back to a case-insensitive match")
        XCTAssertEqual(zip.string("missing"), "")
        let pages = zip.entries.map(\.name).filter { $0.hasPrefix("pages/") }.sorted(by: naturalLess)
        XCTAssertEqual(pages, ["pages/page9.jpg", "pages/page10.jpg"])
    }

    // MARK: Text helpers

    func testStripHtmlAndEntities() {
        XCTAssertEqual(stripHtml("<p>Fish &amp; chips</p><p>&ldquo;Hi&rdquo;&#x2014;there&#33;</p><script>x()</script>"), "Fish & chips\n“Hi”—there!", "matches the server's stripHtml")
        XCTAssertEqual(resolveURL("../books/1.epub", base: "https://lib.example.com/opds/new"), "https://lib.example.com/books/1.epub")
        XCTAssertEqual(OPDS.bookId(3, "https://x/1.epub").count, 20)
    }

    // MARK: OPDS

    static let atom = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/terms/" xmlns:opds="http://opds-spec.org/2010/catalog">
      <title>Calibre&nbsp;Library</title>
      <link rel="next" href="/opds/new?offset=30" type="application/atom+xml;profile=opds-catalog"/>
      <link rel="search" href="/opds/osd" type="application/opensearchdescription+xml"/>
      <entry>
        <title>The Harbour Light</title>
        <id>urn:uuid:1</id>
        <updated>2026-12-01T10:00:00+00:00</updated>
        <author><name>Wren Hallam</name></author>
        <summary type="html">&lt;p&gt;SERIES: Tidewater [2]&lt;/p&gt;&lt;p&gt;A lighthouse keeper.&lt;/p&gt;</summary>
        <link rel="http://opds-spec.org/acquisition" href="/opds/download/1/mobi/" type="application/x-mobipocket-ebook"/>
        <link rel="http://opds-spec.org/acquisition" href="/opds/download/1/epub/" type="application/epub+zip"/>
        <link rel="http://opds-spec.org/image" href="/opds/cover/1" type="image/jpeg"/>
        <link rel="http://opds-spec.org/image/thumbnail" href="/opds/thumb/1" type="image/jpeg"/>
      </entry>
      <entry>
        <title>Authors</title>
        <id>authors</id>
        <link rel="subsection" href="/opds/author" type="application/atom+xml;profile=opds-catalog"/>
      </entry>
    </feed>
    """

    func testParseAtomFeed() throws {
        let f = try OPDS.parse(Data(Self.atom.utf8), base: "https://lib.example.com/opds/new")
        XCTAssertEqual(f.title, "Calibre\u{a0}Library")
        XCTAssertEqual(f.entries.count, 2)
        let b = f.entries[0]
        XCTAssertEqual(b.kind, "book")
        XCTAssertEqual(b.authors ?? [], ["Wren Hallam"])
        XCTAssertEqual(b.format, "epub", "EPUB is preferred and MOBI is skipped")
        XCTAssertEqual(b.series, "Tidewater")
        XCTAssertEqual(b.seriesIndex, "2")
        XCTAssertEqual(b.cover, "https://lib.example.com/opds/cover/1")
        XCTAssertEqual(b.thumb, "https://lib.example.com/opds/thumb/1")
        XCTAssertEqual(OPDS.best(b.acquisitions ?? [])?.href, "https://lib.example.com/opds/download/1/epub/")
        XCTAssertEqual(f.entries[1].kind, "nav")
        XCTAssertEqual(f.entries[1].href, "https://lib.example.com/opds/author")
        XCTAssertEqual(f.next, "https://lib.example.com/opds/new?offset=30")
        XCTAssertTrue(f.searchType.contains("opensearch"))
    }

    func testParseOPDS2() throws {
        let json = """
        {"metadata":{"title":"Komga"},"links":[{"rel":"next","href":"?page=2"}],
         "navigation":[{"title":"Series","href":"/opds/v2/series"}],
         "publications":[{"metadata":{"title":"Night Shift #1","author":[{"name":"Lena Ortiz"}],"belongsTo":{"series":[{"name":"Night Shift","position":1}]}},
           "links":[{"rel":"http://opds-spec.org/acquisition","href":"/api/v1/books/7/file","type":"application/vnd.comicbook+zip"}],
           "images":[{"href":"/api/v1/books/7/thumbnail"}]}]}
        """
        let f = try OPDS.parse(Data(json.utf8), base: "https://komga.example.com/opds/v2/catalog", contentType: "application/opds+json")
        XCTAssertEqual(f.title, "Komga")
        XCTAssertEqual(f.entries.map(\.kind), ["nav", "book"])
        XCTAssertEqual(f.entries[1].format, "cbz")
        XCTAssertEqual(f.entries[1].series, "Night Shift")
        XCTAssertEqual(f.entries[1].seriesIndex, "1")
        XCTAssertEqual(f.next, "https://komga.example.com/opds/v2/catalog?page=2")
    }

    func testRecentUrlDiscovery() {
        var root = ParsedFeed()
        var a = Entry(id: "a", kind: "nav", title: "Series"); a.href = "https://x/opds/series"
        var b = Entry(id: "b", kind: "nav", title: "Recently Added Books"); b.href = "https://x/opds/new"
        root.entries = [a, b]
        XCTAssertEqual(OPDS.recentUrl(LibraryRef(id: 1, type: "generic", url: "https://x/opds", username: "", password: ""), root: root), "https://x/opds/new")
        XCTAssertEqual(OPDS.recentUrl(LibraryRef(id: 1, type: "komga", url: "https://k.example.com/opds/v1.2/catalog", username: "", password: ""), root: ParsedFeed()), "https://k.example.com/opds/v1.2/books/latest")
    }

    // MARK: Sync merge

    func testMergeIsLastWriterWinsWithTombstones() {
        var a = LState(), b = LState()
        a.progress["book"] = LProgress(locator: "a", percent: 0.2, updatedAt: 100)
        b.progress["book"] = LProgress(locator: "b", percent: 0.5, updatedAt: 200)
        a.annotations["n1"] = LAnnotation(id: "n1", bookId: "book", kind: "highlight", locator: "x", text: "t", note: "", color: "yellow", chapterTitle: "", createdAt: 1, updatedAt: 1)
        var deleted = a.annotations["n1"]!; deleted.deleted = true; deleted.updatedAt = 5
        b.annotations["n1"] = deleted
        b.settings.dailyGoalMinutes = 45; b.settings.updatedAt = 10

        var ab = a; ab.merge(b)
        var ba = b; ba.merge(a)
        XCTAssertEqual(ab.progress["book"]?.locator, "b")
        XCTAssertEqual(ba.progress["book"]?.locator, "b", "merge order doesn't matter")
        XCTAssertEqual(ab.annotations["n1"]?.deleted, true, "a later delete wins over the older highlight")
        XCTAssertEqual(ba.annotations["n1"]?.deleted, true)
        XCTAssertEqual(ab.settings.dailyGoalMinutes, 45)
        XCTAssertFalse(ab.merge(b), "merging the same copy again changes nothing")
    }

    // MARK: Book text and recaps

    func testEpubUnitsUseNavTitles() throws {
        let f = tempDir().appendingPathComponent("t.epub")
        try Data(base64Encoded: Self.epubB64)!.write(to: f)
        let units = try BookText.units(file: f, format: "epub")
        XCTAssertEqual(units.count, 2)
        XCTAssertEqual(units[0].title, "The Arrival")
        XCTAssertEqual(units[1].title, "Fog & Bells", "manifest hrefs are percent-decoded and nav anchors ignored")
        XCTAssertTrue(units[0].text.contains("Mara climbed the tower."))
        XCTAssertTrue(units[1].text.contains("the bell rang"))
    }

    func testCutAtFractionStopsAtSentenceEnd() {
        let t = "One two three. Four five six. Seven eight nine."
        let cut = LocalBackend.cutAtFraction(t, 0.25)
        XCTAssertEqual(cut, "One two three.")
        XCTAssertEqual(LocalBackend.cutAtFraction(t, 1), t)
        let chunks = LocalBackend.chunkUnits([TextUnit(index: 0, title: "A", text: String(repeating: "x", count: 20000))])
        XCTAssertEqual(chunks.count, 2)
    }

    // MARK: On-device API

    func backend() -> LocalBackend { LocalBackend(directory: tempDir(), cacheDirectory: tempDir(), sync: CloudSync(enabled: false)) }

    func call<T: Decodable>(_ be: LocalBackend, _ method: String, _ path: String, _ body: [String: Any]? = nil, as: T.Type = T.self) async throws -> T {
        let data = try await be.handle(method: method, path: path, body: body.map { try! JSONSerialization.data(withJSONObject: $0) })
        return try JSONDecoder().decode(T.self, from: data)
    }

    func testReadingFlowWithoutAServer() async throws {
        let be = backend()
        let src: Source = try await call(be, "POST", "/api/sources", ["name": "Books", "type": "calibre-web", "url": "https://books.example.com/opds", "username": "me", "password": ""])
        XCTAssertEqual(src.name, "Books")

        var entry = Entry(id: "urn:1", kind: "book", title: "The Harbour Light")
        entry.authors = ["Wren Hallam"]
        entry.acquisitions = [Acquisition(href: "https://books.example.com/opds/download/1/epub/", type: "application/epub+zip", format: "epub")]
        let entryJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))
        let book: Book = try await call(be, "POST", "/api/books", ["sourceId": src.id, "entry": entryJSON])
        XCTAssertEqual(book.format, "epub")
        XCTAssertEqual(book.id, OPDS.bookId(src.id, "https://books.example.com/opds/download/1/epub/"))
        XCTAssertEqual(book.coverUrl, "")

        let _: OK = try await call(be, "PUT", "/api/books/\(book.id)/progress", ["locator": "epubcfi(/6/4)", "percent": 0.42, "chapterIndex": 3, "chapterTitle": "Three Bells", "chapterFraction": 0.5])
        let reading: [Book] = try await call(be, "GET", "/api/books?status=reading")
        XCTAssertEqual(reading.map(\.id), [book.id])
        XCTAssertEqual(reading[0].progress.percent, 0.42, accuracy: 0.0001)
        XCTAssertEqual(reading[0].progress.chapterTitle, "Three Bells")
        XCTAssertFalse(reading[0].recapOffer, "no AI provider configured")

        let today = await AppModel.today
        let _: OK = try await call(be, "POST", "/api/sessions", ["id": "s1", "bookId": book.id, "day": today, "startedAt": 1, "seconds": 1500, "pages": 10, "percentStart": 0.3, "percentEnd": 0.42, "mode": "read"])
        let stats: Stats = try await call(be, "GET", "/api/stats?today=\(today)")
        XCTAssertEqual(stats.today.minutes, 25)
        XCTAssertEqual(stats.streak.current, 1)
        XCTAssertEqual(stats.month.books.first?.title, "The Harbour Light")

        let a: Annotation = try await call(be, "POST", "/api/books/\(book.id)/annotations", ["kind": "highlight", "locator": "cfi", "text": "The fog came in", "color": "blue", "note": "", "chapterTitle": "Three Bells"])
        var list: [Annotation] = try await call(be, "GET", "/api/books/\(book.id)/annotations")
        XCTAssertEqual(list.map(\.text), ["The fog came in"])
        let _: OK = try await call(be, "DELETE", "/api/annotations/\(a.id)")
        list = try await call(be, "GET", "/api/books/\(book.id)/annotations")
        XCTAssertTrue(list.isEmpty)

        let fin: Book = try await call(be, "POST", "/api/books/\(book.id)/finished", [:])
        XCTAssertNotNil(fin.finishedAt)
        let stillReading: [Book] = try await call(be, "GET", "/api/books?status=reading")
        let finished: [Book] = try await call(be, "GET", "/api/books?status=finished")
        XCTAssertTrue(stillReading.isEmpty)
        XCTAssertEqual(finished.count, 1)

        let st: ServerSettings = try await call(be, "PUT", "/api/settings", ["dailyGoalMinutes": 30, "recapMode": "auto", "ai": ["provider": "ollama", "ollamaUrl": "http://localhost:11434"]])
        XCTAssertEqual(st.dailyGoalMinutes, 30)
        XCTAssertEqual(st.recapMode, "auto")
        XCTAssertEqual(st.ai?.provider, "ollama")
        XCTAssertEqual(st.aiReady, true)

        let _: OK = try await call(be, "DELETE", "/api/sources/\(src.id)")
        let remaining: [Source] = try await call(be, "GET", "/api/sources")
        XCTAssertTrue(remaining.isEmpty)
    }

    func testUnknownRouteExplainsServerOnly() async {
        do { _ = try await backend().handle(method: "GET", path: "/api/nope", body: nil); XCTFail("expected an error") }
        catch { XCTAssertEqual((error as? LocalError)?.status, 404) }
    }

    func testStatsStreaks() async throws {
        let be = backend()
        let today = "2026-12-16"
        for (i, d) in ["2026-12-16", "2026-12-15", "2026-12-14", "2026-12-10", "2026-12-09"].enumerated() {
            let _: OK = try await call(be, "POST", "/api/sessions", ["id": "s\(i)", "bookId": "b", "day": d, "seconds": 600])
        }
        let s: Stats = try await call(be, "GET", "/api/stats?today=\(today)")
        XCTAssertEqual(s.streak.current, 3)
        XCTAssertEqual(s.streak.longest, 3)
        XCTAssertEqual(s.week.count, 7)
        XCTAssertEqual(s.days.count, 365)
        XCTAssertEqual(s.totalMinutes, 50)
    }

    func testMalformedZipThrowsInsteadOfCrashing() {
        XCTAssertThrowsError(try ZipReader(data: Data("not a zip".utf8)))
        // Valid EOCD signature pointing past end of buffer
        var bad = Data(count: 22)
        bad[0] = 0x50; bad[1] = 0x4b; bad[2] = 0x05; bad[3] = 0x06
        bad[10] = 1 // 1 entry
        bad[16] = 0xff; bad[17] = 0xff // out-of-range central directory offset
        XCTAssertThrowsError(try ZipReader(data: bad))
        XCTAssertThrowsError(try ZipReader.inflate(Data([0x00]), size: -1))
        XCTAssertThrowsError(try ZipReader.inflate(Data([0x00]), size: ZipReader.maxEntryBytes + 1))
    }

    func testAudiobookshelfLabelAndSummaryDecoding() {
        let abs = Source(id: 1, name: "Audio", type: "audiobookshelf", url: "https://abs.example.com")
        XCTAssertEqual(abs.typeLabel, "Audiobookshelf")
        let ref = LibraryRef(id: 1, type: "audiobookshelf", url: "https://abs.example.com/abs/", username: "", password: "tok")
        let item: JSON = [
            "id": "li_1",
            "media": [
                "duration": 3600,
                "metadata": ["title": "Storm &amp; Tide", "description": "<p>Salt &amp; wind &mdash; a voyage.</p>", "authorName": "Wren Hallam"]
            ]
        ]
        let e = ABS.entry(ref, item)
        XCTAssertEqual(e.format, "audio")
        XCTAssertEqual(e.summary, "Salt & wind — a voyage.")
        XCTAssertEqual(e.cover, "https://abs.example.com/abs/api/items/li_1/cover?width=480")
    }

    func testStrictSchemeAndHighlightFallback() async {
        let ref = LibraryRef(id: 1, type: "generic", url: "https://books.example.com/opds", username: "", password: "")
        XCTAssertThrowsError(try OPDS.request(ref, "httpx://books.example.com/opds"))
        XCTAssertThrowsError(try OPDS.request(ref, "file:///etc/passwd"))
        let fallback = await EPUBModel.colorHex(for: "unknown-color")
        XCTAssertEqual(fallback, "#f2c94c")
        let empty = await EPUBModel.colorHex(for: "")
        XCTAssertEqual(empty, "#f2c94c")
    }

    func testNormalizeLibraryURLAndLinkOrCopy() throws {
        XCTAssertEqual(normalizeLibraryURL("HTTPS://Books.Example.com/opds/"), "https://books.example.com/opds")
        XCTAssertEqual(normalizeLibraryURL("https://books.example.com/opds"), "https://books.example.com/opds")
        XCTAssertEqual(normalizeLibraryURL("http://192.168.1.50:8080/"), "http://192.168.1.50:8080")

        let d = tempDir()
        let src = d.appendingPathComponent("a.epub"), dst = d.appendingPathComponent("b.epub")
        try Data("book-bytes".utf8).write(to: src)
        APIClient.linkOrCopy(from: src, to: dst)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "source file stays intact")
        XCTAssertEqual(try Data(contentsOf: dst), Data("book-bytes".utf8))
    }

    func testImportFromServerMergesWithoutDuplicates() async throws {
        let be = backend()
        let json = """
        {
          "sources": [{"id": 1, "name": "Calibre", "type": "calibre-web", "url": "https://books.example.com/opds/", "username": "me", "password": ""}],
          "books": [{
            "id": "srvbook1", "sourceId": 1, "title": "The Harbour Light", "authors": "Wren Hallam",
            "acqHref": "https://books.example.com/download/1.epub", "acqType": "application/epub+zip", "format": "epub",
            "addedAt": 1000, "lastOpened": 5000, "finishedAt": 0, "archivedAt": 0,
            "locator": "epubcfi(/6/8)", "percent": 0.6, "chapterIndex": 4, "chapterTitle": "Fog", "chapterFraction": 0.5, "progressAt": 5000
          }],
          "sessions": [{"id": "sess1", "bookId": "srvbook1", "day": "2026-12-16", "startedAt": 4000, "seconds": 900, "pages": 12, "percentStart": 0.4, "percentEnd": 0.6, "mode": "read"}],
          "annotations": [{"id": "ann1", "bookId": "srvbook1", "kind": "highlight", "locator": "epubcfi(/6/8)", "text": "The bell rang.", "note": "Key clue", "color": "blue", "chapterTitle": "Fog", "createdAt": 4500}],
          "settings": {"dailyGoalMinutes": 35, "yearlyGoalBooks": 30, "recapMode": "auto", "recapMinBreakHours": 4}
        }
        """
        let export = try JSONDecoder().decode(ServerExport.self, from: Data(json.utf8))
        let r1 = await be.importFromServer(export)
        XCTAssertEqual(r1.libraries, 1)
        XCTAssertEqual(r1.books, 1)
        XCTAssertEqual(r1.sessions, 1)
        XCTAssertEqual(r1.annotations, 1)

        let summary = await be.localSummary()
        XCTAssertEqual(summary.libraries, 1)
        XCTAssertEqual(summary.books, 1)

        // Importing again matches existing library by normalized URL and doesn't duplicate it
        let r2 = await be.importFromServer(export)
        XCTAssertEqual(r2.libraries, 0)
        let reading: [Book] = try await call(be, "GET", "/api/books?status=reading")
        XCTAssertEqual(reading.count, 1)
        XCTAssertEqual(reading[0].progress.percent, 0.6, accuracy: 0.0001)
        let anns: [Annotation] = try await call(be, "GET", "/api/books/\(reading[0].id)/annotations")
        XCTAssertEqual(anns.first?.note, "Key clue")
        let settings: ServerSettings = try await call(be, "GET", "/api/settings")
        XCTAssertEqual(settings.dailyGoalMinutes, 35)
    }
}
