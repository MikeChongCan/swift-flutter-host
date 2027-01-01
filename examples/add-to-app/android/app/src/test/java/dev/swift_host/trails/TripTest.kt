package dev.swift_host.trails

import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class TripTest {
    @Test fun editsQuotesAndDecisionsHaveTheSameShapeAsSwift() {
        val draft = Json.decodeFromString<GroupDraft>("""{"guests":3,"name":"北"}""")
        assertEquals("""{"guests":3,"dollars":24}""", Json.encodeToString(draft.quote()))
        assertEquals(draft, Json.decodeFromString<Decision>("""{"saved":{"name":"北","guests":3}}""").saved)
        assertNull(Json.decodeFromString<Decision>("{}").saved)
    }

    @Test fun anInvalidSelectionCannotEnterSavedState() {
        assertThrows(IllegalArgumentException::class.java) { GroupDraft("a", 9) }
        assertThrows(IllegalArgumentException::class.java) { GroupDraft("北".repeat(86), 2) }
    }
}
