package do_mangopos.mangoposrestaurant

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Actualizaciones de la app en Android (20261125_0001): abre el instalador
 * del sistema con el APK que la app ya bajó y verificó (firma de MangoPOS +
 * sha256, lib/core/update/app_update_installer.dart). Android siempre pide
 * confirmar; la primera vez pide además permitir "Instalar apps
 * desconocidas" para MangoPOS. Solo instala encima si el APK nuevo lleva la
 * misma firma de Android que el instalado.
 *
 * Canal `mangopos/update`: install(path) → "opened" (se abrió el instalador)
 * o "permission" (se abrió el ajuste para permitirlo).
 */
class UpdateInstaller(private val activity: Activity) {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "mangopos/update").setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            if (path == null) {
                result.error("args", "Falta el APK.", null)
                return@setMethodCallHandler
            }
            try {
                result.success(install(File(path)))
            } catch (e: Exception) {
                result.error("install", e.message, null)
            }
        }
    }

    private fun install(apk: File): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            activity.startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ),
            )
            return "permission"
        }
        // El APK está en files/updates (update_paths.xml): se comparte con el
        // instalador solo para leerlo.
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        activity.startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
        )
        return "opened"
    }
}
