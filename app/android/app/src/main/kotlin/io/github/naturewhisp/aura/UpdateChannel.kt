package io.github.naturewhisp.aura

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Canale `aura/update`: permesso e installazione dell'aggiornamento scaricato. */
class UpdateChannel(private val activity: MainActivity) : MethodChannel.MethodCallHandler {
    private val installer = UpdateInstaller(activity)

    init {
        queue.execute { installer.abandonStale() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canInstall" -> result.success(activity.packageManager.canRequestPackageInstalls())
            "requestPermission" -> {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                )
                runCatching { activity.startActivity(settings) }
                result.success(null)
            }
            "install" -> {
                install(
                    call.argument<String>("fileName")!!,
                    call.argument<Number>("sizeBytes")!!.toLong(),
                    call.argument<String>("sha256")!!,
                )
                result.success(null)
            }
            "installStatus" -> result.success(
                mapOf(
                    "phase" to when (UpdateInstallState.phase) {
                        UpdateInstallState.Phase.IDLE -> "idle"
                        UpdateInstallState.Phase.INSTALLING -> "installing"
                        UpdateInstallState.Phase.NEEDS_CONFIRMATION -> "needsConfirmation"
                        UpdateInstallState.Phase.FAILED -> "failed"
                    },
                    "error" to UpdateInstallState.errorCode,
                    "fileName" to UpdateInstallState.fileName,
                ),
            )
            else -> result.notImplemented()
        }
    }

    /** Risponde subito: la copia prosegue e si segue con `installStatus`. */
    private fun install(fileName: String, sizeBytes: Long, sha256: String) {
        if (!UpdateInstallState.begin(fileName)) return
        val apk = updateFile(activity.filesDir, fileName)
            ?: return UpdateInstallState.fail(EngineException.MODEL_MISSING)
        queue.execute { installer.install(apk, sizeBytes, sha256) }
    }

    private companion object {
        /** Non [ModelTransfer.queue]: un download di un modello la occupa anche per decine di minuti. */
        val queue = Executors.newSingleThreadExecutor { Thread(it, "aura-update") }
    }
}
