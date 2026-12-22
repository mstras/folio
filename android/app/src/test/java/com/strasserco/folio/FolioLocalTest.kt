package com.strasserco.folio

import com.strasserco.folio.data.Book
import com.strasserco.folio.data.ExportAnnotation
import com.strasserco.folio.data.ExportBook
import com.strasserco.folio.data.ExportSession
import com.strasserco.folio.data.ExportSource
import com.strasserco.folio.data.FolioApi
import com.strasserco.folio.data.FolioJson
import com.strasserco.folio.data.InMemorySecretStore
import com.strasserco.folio.data.LSession
import com.strasserco.folio.data.LState
import com.strasserco.folio.data.LocalBackend
import com.strasserco.folio.data.LocalStats
import com.strasserco.folio.data.LocalStore
import com.strasserco.folio.data.OpdsClient
import com.strasserco.folio.data.ServerExport
import com.strasserco.folio.data.Source
import com.strasserco.folio.data.Stats
import com.strasserco.folio.data.isValidHttpUrl
import com.strasserco.folio.data.normalizeLibraryUrl
import com.strasserco.folio.data.stripHtml
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FolioLocalTest {
    @get:Rule
    val tmp = TemporaryFolder()

    @Test
    fun testParseAtomFeed() {
        val xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <feed xmlns="http://www.w3.org/2005/Atom">
              <title>Calibre Library</title>
              <link rel="next" href="/opds?page=2" />
              <entry>
                <id>urn:book:1</id>
                <title>Dune</title>
                <author><name>Frank Herbert</name></author>
                <summary>&lt;p&gt;Desert &amp;amp; spice &amp;mdash; classic.&lt;/p&gt;</summary>
                <link rel="http://opds-spec.org/acquisition" href="/download/1.epub" type="application/epub+zip" />
                <link rel="http://opds-spec.org/image" href="/cover/1.jpg" />
              </entry>
            </feed>
        """.trimIndent()
        val feed = OpdsClient.parseAtom(xml, "https://books.example.com/opds")
        assertEquals("Calibre Library", feed.title)
        assertEquals("https://books.example.com/opds?page=2", feed.links.next)
        assertEquals(1, feed.entries.size)
        val e = feed.entries.first()
        assertTrue(e.isBook)
        assertEquals("Dune", e.title)
        assertEquals("Frank Herbert", e.authorLine)
        assertEquals("epub", e.format)
        assertEquals("https://books.example.com/cover/1.jpg", e.cover)
        assertTrue(e.summary!!.contains("Desert"))
    }

    @Test
    fun testParseOpds2Feed() {
        val json = """
            {
              "metadata": { "title": "OPDS 2 Feed" },
              "links": [ { "rel": "next", "href": "/next" } ],
              "publications": [
                {
                  "metadata": { "title": "Piranesi", "identifier": "id-1", "author": { "name": "Susanna Clarke" } },
                  "links": [ { "rel": "http://opds-spec.org/acquisition", "href": "/piranesi.epub", "type": "application/epub+zip" } ],
                  "images": [ { "href": "/piranesi.jpg" } ]
                }
              ]
            }
        """.trimIndent()
        val feed = OpdsClient.parseOpds2(json, "https://opds.example.com/catalog")
        assertEquals("OPDS 2 Feed", feed.title)
        assertEquals("https://opds.example.com/next", feed.links.next)
        assertEquals(1, feed.entries.size)
        assertEquals("Piranesi", feed.entries.first().title)
        assertEquals("Susanna Clarke", feed.entries.first().authorLine)
        assertEquals("epub", feed.entries.first().format)
    }

    @Test
    fun testAudiobookshelfReverseProxyAndHtmlDecoding() {
        assertEquals(
            "https://home.example.com/abs/api/libraries",
            OpdsClient.absUrl("https://home.example.com/abs/", "/api/libraries"),
        )
        assertEquals(
            "Audiobookshelf",
            Source(1, "ABS", "audiobookshelf", "https://home.example.com/abs").typeLabel,
        )
        assertEquals("Tom & Jerry — \"hello\" 'world'", stripHtml("<p>Tom &amp; Jerry &mdash; &quot;hello&quot; &#39;world&#39;</p>"))

        val absItem = FolioJson.parseToJsonElement(
            """
            {
              "id": "li_123",
              "media": {
                "numAudioFiles": 4,
                "metadata": { "title": "Project Hail Mary", "authorName": "Andy Weir", "description": "<p>Ryland &amp; Rocky</p>" }
              }
            }
            """.trimIndent()
        ).jsonObject
        val entry = OpdsClient.parseAbsItem("https://home.example.com/abs", absItem)
        assertNotNull(entry)
        assertEquals("audio", entry!!.format)
        assertEquals("https://home.example.com/abs/api/items/li_123/cover", entry.cover)
        assertEquals("Ryland & Rocky", entry.summary)
    }

    @Test
    fun testUrlValidationNormalizationAndLinkOrCopy() {
        assertTrue(isValidHttpUrl("https://folio.example.com:8443/opds"))
        assertTrue(isValidHttpUrl("http://192.168.1.20:8085"))
        assertFalse(isValidHttpUrl("file:///etc/passwd"))
        assertFalse(isValidHttpUrl("javascript:alert(1)"))

        assertEquals(
            normalizeLibraryUrl("HTTPS://Books.Example.com:443/opds/"),
            normalizeLibraryUrl("https://books.example.com/opds"),
        )

        val src = File(tmp.root, "old.epub").apply { writeText("epub-bytes") }
        val dst = File(tmp.root, "new.epub")
        FolioApi.linkOrCopy(src, dst)
        assertTrue(src.exists())
        assertTrue(dst.exists())
        assertEquals("epub-bytes", dst.readText())
    }

    @Test
    fun testLocalBackendReadingFlowAndServerImport() = runTest {
        val storeDir = tmp.newFolder("store")
        val booksDir = tmp.newFolder("books")
        val cacheDir = tmp.newFolder("cache")
        val secrets = InMemorySecretStore()
        val backend = LocalBackend(LocalStore(storeDir), booksDir, cacheDir, secrets)

        // Add source & book without a server
        val srcJson = backend.handle(
            "POST",
            "/api/sources",
            """{"name":"My Library","type":"calibre-web","url":"https://books.example.com/opds/"}""",
        )
        val createdSrc = FolioJson.decodeFromString<Source>(srcJson)
        assertEquals(1, createdSrc.id)

        val bookJson = backend.handle(
            "POST",
            "/api/books",
            """{"sourceId":1,"title":"The Hobbit","authors":["J.R.R. Tolkien"],"acqHref":"https://books.example.com/hobbit.epub","format":"epub"}""",
        )
        val book = FolioJson.decodeFromString<Book>(bookJson)
        assertEquals("The Hobbit", book.title)

        backend.handle(
            "PUT",
            "/api/books/${book.id}/progress",
            """{"locator":"epubcfi(/6/4)","percent":0.42,"chapterIndex":2,"chapterTitle":"Chapter 2"}""",
        )
        backend.handle(
            "POST",
            "/api/sessions",
            """{"bookId":"${book.id}","day":"2026-12-21","startedAt":1766300000000,"seconds":900}""",
        )
        val stats = FolioJson.decodeFromString<Stats>(backend.handle("GET", "/api/stats?today=2026-12-21"))
        assertEquals(15, stats.today.minutes)
        assertEquals(1, stats.streak.current)

        // Reverse handoff import deduplicates normalized source URL & keeps newer timestamps
        val export = ServerExport(
            sources = listOf(
                ExportSource(99, "My Library", "calibre-web", "https://BOOKS.example.com:443/opds", password = "secret"),
                ExportSource(100, "ABS", "audiobookshelf", "https://abs.example.com", password = "token"),
            ),
            books = listOf(
                ExportBook(
                    id = "srv-book-1",
                    sourceId = 99,
                    title = "The Hobbit",
                    authors = "J.R.R. Tolkien",
                    acqHref = "https://books.example.com/hobbit.epub",
                    format = "epub",
                    locator = "epubcfi(/6/2)",
                    percent = 0.10,
                    progressAt = 1000.0, // older than local progress -> must NOT overwrite 0.42
                ),
            ),
            sessions = listOf(
                ExportSession("sess-1", "srv-book-1", "2026-12-20", 1766200000000.0, 600),
            ),
            annotations = listOf(
                ExportAnnotation("ann-1", "srv-book-1", "highlight", "epubcfi(/6/4)", "In a hole in the ground"),
            ),
        )
        val report = backend.importFromServer(export)
        assertEquals(1, report.sourcesAdded) // Only ABS added; Calibre-Web deduplicated
        assertEquals(2, backend.localSummary().sources)
        assertEquals(1, report.sessionsImported)
        assertEquals(1, report.annotationsImported)

        val refreshedBook = FolioJson.decodeFromString<Book>(backend.handle("GET", "/api/books/${book.id}"))
        assertEquals(0.42, refreshedBook.progress.percent, 0.001)
    }

    @Test
    fun testStatsStreaks() {
        val st = LState()
        st.sessions["1"] = LSession("1", "b1", "2026-12-19", 0.0, 600)
        st.sessions["2"] = LSession("2", "b1", "2026-12-20", 0.0, 600)
        st.sessions["3"] = LSession("3", "b1", "2026-12-21", 0.0, 900)
        val stats = LocalStats.compute(st, todayStr = "2026-12-21")
        assertEquals(3, stats.streak.current)
        assertEquals(3, stats.streak.longest)
        assertEquals(15, stats.today.minutes)
    }
}
