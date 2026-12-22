package io.github.naturewhisp.aura

import android.content.Intent
import android.content.pm.PackageInstaller
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class UpdateInstallerTest {
    private val content = ByteArray(9_000_000) { (it * 31 % 251).toByte() }
    private val hash = digest(content.inputStream())!!

    /** Lo stato è unico per il processo: ogni test parte da un fallimento, che permette di ricominciare. */
    @Before fun reset() = UpdateInstallState.fail("installFailed")

    private fun rejected(source: ByteArray, size: Long = content.size.toLong()): ByteArrayOutputStream {
        val target = ByteArrayOutputStream()
        val error = assertThrows(EngineException::class.java) {
            copyVerified(source.inputStream(), target, size, hash)
        }
        assertEquals(EngineException.MODEL_CORRUPT, error.code)
        return target
    }

    @Test fun `copia i byte quando dimensione e impronta coincidono`() {
        val target = ByteArrayOutputStream()
        copyVerified(content.inputStream(), target, content.size.toLong(), hash)
        assertArrayEquals(content, target.toByteArray())
    }

    @Test fun `rifiuta un file con un byte cambiato`() {
        rejected(content.copyOf().also { it[1234] = (it[1234] + 1).toByte() })
    }

    @Test fun `rifiuta un file più lungo del previsto senza leggerlo tutto`() {
        val source = content.inputStream()
        val target = ByteArrayOutputStream()
        assertThrows(EngineException::class.java) { copyVerified(source, target, 10, hash) }
        assertTrue(target.size() <= 10)
        assertTrue(source.available() > 0)
    }

    @Test fun `rifiuta un file troncato`() {
        rejected(content.copyOf(content.size - 1))
    }

    @Test fun `traduce gli esiti di Android`() {
        assertEquals("declined", installFailureCode(PackageInstaller.STATUS_FAILURE_ABORTED))
        assertEquals("blocked", installFailureCode(PackageInstaller.STATUS_FAILURE_BLOCKED))
        assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_INVALID))
        assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_CONFLICT))
        assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_INCOMPATIBLE))
        assertEquals("noSpace", installFailureCode(PackageInstaller.STATUS_FAILURE_STORAGE))
        assertEquals("installFailed", installFailureCode(PackageInstaller.STATUS_FAILURE_TIMEOUT))
        assertEquals("installFailed", installFailureCode(PackageInstaller.STATUS_FAILURE))
    }

    @Test fun `accetta solo un nome di file dentro la cartella degli aggiornamenti`() {
        val files = File("dati")
        assertEquals(File(File(files, "updates"), "aura-1.2.3.apk"), updateFile(files, "aura-1.2.3.apk"))
        for (bad in listOf("", ".", "..", "../a.apk", "a/b.apk", "a\\b.apk", "a..apk")) {
            assertNull(bad, updateFile(files, bad))
        }
    }

    @Test fun `riconosce lo spazio finito`() {
        assertTrue(isNoSpace(IOException("write failed: ENOSPC (No space left on device)"), Long.MAX_VALUE, 10))
        assertTrue(isNoSpace(IOException("Requested internal only, but not enough space"), Long.MAX_VALUE, 10))
        assertTrue(isNoSpace(IOException("Failed to allocate 10 because only 5 allocatable"), Long.MAX_VALUE, 10))
        assertTrue(isNoSpace(IOException("altro"), 5, 10))
        assertFalse(isNoSpace(IOException("altro"), Long.MAX_VALUE, 10))
        assertFalse(isNoSpace(SecurityException("space"), 5, 10))
    }

    @Test fun `una seconda installazione mentre la prima lavora è ignorata`() {
        assertTrue(UpdateInstallState.begin("a.apk"))
        assertFalse(UpdateInstallState.begin("b.apk"))
        assertEquals("a.apk", UpdateInstallState.fileName)
        assertEquals(UpdateInstallState.Phase.INSTALLING, UpdateInstallState.phase)
        assertNull(UpdateInstallState.errorCode)
    }

    @Test fun `l'esito di una sessione vecchia non cambia lo stato`() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.sessionId = 7
        UpdateInstallState.onResult(6, PackageInstaller.STATUS_FAILURE_ABORTED, null)
        assertEquals(UpdateInstallState.Phase.INSTALLING, UpdateInstallState.phase)
        UpdateInstallState.onResult(7, PackageInstaller.STATUS_FAILURE_ABORTED, null)
        assertEquals(UpdateInstallState.Phase.FAILED, UpdateInstallState.phase)
        assertEquals("declined", UpdateInstallState.errorCode)
    }

    @Test fun `un esito arrivato dopo il fallimento non lo sovrascrive`() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.sessionId = 10
        UpdateInstallState.fail("installFailed")
        // Abbandonando la sessione Android manda ABORTED, a volte due volte.
        repeat(2) { UpdateInstallState.onResult(10, PackageInstaller.STATUS_FAILURE_ABORTED, null) }
        assertEquals(UpdateInstallState.Phase.FAILED, UpdateInstallState.phase)
        assertEquals("installFailed", UpdateInstallState.errorCode)
    }

    @Test fun `conferma richiesta senza finestra da aprire, fallisce`() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.sessionId = 8
        UpdateInstallState.onResult(8, PackageInstaller.STATUS_PENDING_USER_ACTION, null)
        assertEquals("installFailed", UpdateInstallState.errorCode)
    }

    @Test fun `la conferma si apre una volta sola, poi si può riprovare`() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.sessionId = 9
        UpdateInstallState.onResult(9, PackageInstaller.STATUS_PENDING_USER_ACTION, Intent())
        assertEquals(UpdateInstallState.Phase.NEEDS_CONFIRMATION, UpdateInstallState.phase)
        // Ancora da mostrare: non si ricomincia.
        assertFalse(UpdateInstallState.begin("a.apk"))
        assertNotNull(UpdateInstallState.takeConfirmation())
        assertNull(UpdateInstallState.takeConfirmation())
        // Mostrata e rimasta senza esito: non deve bloccare un nuovo tentativo.
        assertTrue(UpdateInstallState.begin("a.apk"))
    }

    @Test fun `un nuovo download toglie solo il fallimento del suo file`() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.clearFailure("a.apk")
        assertEquals(UpdateInstallState.Phase.INSTALLING, UpdateInstallState.phase)
        UpdateInstallState.fail("declined")
        UpdateInstallState.clearFailure("b.apk")
        assertEquals("declined", UpdateInstallState.errorCode)
        UpdateInstallState.clearFailure("a.apk")
        assertEquals(UpdateInstallState.Phase.IDLE, UpdateInstallState.phase)
        assertNull(UpdateInstallState.errorCode)
    }
}
