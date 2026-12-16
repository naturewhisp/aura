package io.github.naturewhisp.aura

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ModelFileTest {
    @get:Rule val folder = TemporaryFolder()

    // SHA-256 di "abc".
    private val sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private fun code(block: () -> Unit) = assertThrows(EngineException::class.java) { block() }.code

    @Test fun `file giusto accettato anche al secondo controllo`() {
        val file = folder.newFile("m").apply { writeText("abc") }
        repeat(2) { ModelFile(file, 3, sha).verify() }
    }

    @Test fun `file assente`() =
        assertEquals("modelMissing", code { ModelFile(folder.root.resolve("no"), 3, sha).verify() })

    @Test fun `file incompleto`() {
        val file = folder.newFile("m").apply { writeText("ab") }
        assertEquals("modelCorrupt", code { ModelFile(file, 3, sha).verify() })
    }

    @Test fun `file alterato dopo un controllo riuscito`() {
        val file = folder.newFile("m").apply { writeText("abc") }
        ModelFile(file, 3, sha).verify()
        file.writeText("abd")
        file.setLastModified(file.lastModified() + 5000)
        assertEquals("modelCorrupt", code { ModelFile(file, 3, sha).verify() })
    }
}
