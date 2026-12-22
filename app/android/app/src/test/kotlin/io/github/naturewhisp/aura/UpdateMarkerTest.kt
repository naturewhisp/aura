package io.github.naturewhisp.aura

import android.content.Intent
import android.content.pm.PackageInstaller
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UpdateMarkerTest {
    @get:Rule val folder = TemporaryFolder()

    private val marker by lazy { UpdateMarker(folder.root) }
    private val exists get() = File(folder.root, "updates/installing").exists()

    @Before fun reset() {
        UpdateInstallState.fail("installFailed")
        folder.newFolder("updates")
    }

    private fun installing() {
        UpdateInstallState.begin("a.apk")
        UpdateInstallState.sessionId = 7
        marker.write()
        assertTrue(exists)
    }

    /** Come fa il ricevitore dell'esito. */
    private fun result(id: Int, status: Int, intent: Intent? = null) {
        UpdateInstallState.onResult(id, status, intent)
        marker.onResult(status)
    }

    @Test fun `la versione nuova avvisa una volta sola`() {
        marker.write()
        assertTrue(marker.takeForNotice(isForeground = false))
        assertFalse(exists)
        assertFalse(marker.takeForNotice(isForeground = false))
    }

    @Test fun `un'installazione fatta a mano non avvisa`() {
        assertFalse(marker.takeForNotice(isForeground = false))
    }

    @Test fun `con l'app già in vista non avvisa, né dopo`() {
        marker.write()
        assertFalse(marker.takeForNotice(isForeground = true))
        assertFalse(marker.takeForNotice(isForeground = false))
    }

    @Test fun `senza cartella manca solo l'avviso`() {
        File(folder.root, "updates").delete()
        marker.write()
        assertFalse(marker.takeForNotice(isForeground = false))
    }

    @Test fun `un'installazione rifiutata o fallita toglie il segnaposto`() {
        installing()
        result(7, PackageInstaller.STATUS_FAILURE_ABORTED)
        assertFalse(exists)
    }

    @Test fun `una conferma senza finestra toglie il segnaposto`() {
        installing()
        result(7, PackageInstaller.STATUS_PENDING_USER_ACTION)
        assertFalse(exists)
    }

    @Test fun `resta mentre si aspetta la conferma, anche tornando nell'app`() {
        installing()
        result(7, PackageInstaller.STATUS_PENDING_USER_ACTION, Intent())
        assertTrue(exists)
        UpdateInstallState.takeConfirmation()
        marker.clearIfIdle()
        assertTrue(exists)
    }

    @Test fun `l'esito di una sessione vecchia non tocca l'installazione in corso`() {
        installing()
        result(6, PackageInstaller.STATUS_FAILURE_ABORTED)
        assertTrue(exists)
    }

    @Test fun `il rifiuto arrivato in un processo nuovo toglie il segnaposto`() {
        marker.write()
        result(7, PackageInstaller.STATUS_FAILURE_ABORTED)
        assertFalse(exists)
    }

    @Test fun `il successo lo lascia alla versione nuova`() {
        marker.write()
        result(7, PackageInstaller.STATUS_SUCCESS)
        assertTrue(exists)
    }

    @Test fun `aprire l'app toglie un segnaposto rimasto`() {
        marker.write()
        marker.clearIfIdle()
        assertFalse(exists)
    }

    @Test fun `ogni notifica ha il suo identificativo`() {
        val model = AppNotifications.downloadResult(ModelSpec("", "m.bin", 1, ""))
        val update = AppNotifications.downloadResult(ModelSpec("", "a.apk", 1, "", ModelSpec.UPDATES))
        assertEquals(4, setOf(AppNotifications.PROGRESS, model, update, AppNotifications.UPDATED).size)
    }
}
