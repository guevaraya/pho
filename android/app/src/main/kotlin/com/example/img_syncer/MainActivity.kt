package com.guevaraya.pho

import android.Manifest
import android.app.NotificationManager
import android.content.pm.PackageManager
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import run.Run

import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.content.Intent
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import java.io.File


class MainActivity : FlutterActivity() {
  private val CHANNEL = "com.guevaraya.img_syncer/RunGrpcServer"
  private var notificationPermissionResult: MethodChannel.Result? = null

  override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler {
        call,
        result ->
      if (call.method == "RunGrpcServer") {
        val re =  Run.runGrpcServer()
        result.success(re)
      } else if (call.method == "scanFile") {
        scanFile(call.argument("path"), call.argument("volumeName"), call.argument("relativePath"), call.argument("mimeType"))
        result.success(null)
      } else {
        result.notImplemented()
      }
    }
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "com.guevaraya.img_syncer/backgroundSyncScheduler"
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "schedule" -> {
          val intervalMinutes = call.argument<Int>("intervalMinutes")
          val wifiOnly = call.argument<Boolean>("wifiOnly")
          if (intervalMinutes == null || wifiOnly == null) {
            result.error("INVALID_ARGS", "Missing intervalMinutes or wifiOnly", null)
            return@setMethodCallHandler
          }
          try {
            BackgroundSyncScheduler.schedule(
              applicationContext,
              intervalMinutes,
              wifiOnly
            )
            result.success(null)
          } catch (error: Exception) {
            result.error("SCHEDULE_FAILED", error.message, null)
          }
        }
        "scheduleNow" -> {
          val wifiOnly = call.argument<Boolean>("wifiOnly")
          if (wifiOnly == null) {
            result.error("INVALID_ARGS", "Missing wifiOnly", null)
            return@setMethodCallHandler
          }
          try {
            BackgroundSyncScheduler.scheduleImmediately(applicationContext, wifiOnly)
            result.success(null)
          } catch (error: Exception) {
            result.error("SCHEDULE_FAILED", error.message, null)
          }
        }
        "cancel" -> {
          try {
            BackgroundSyncScheduler.cancel(applicationContext)
            result.success(null)
          } catch (error: Exception) {
            result.error("CANCEL_FAILED", error.message, null)
          }
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "com.guevaraya.img_syncer/notificationPermission"
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "hasNotificationPermission" -> result.success(hasNotificationPermission())
        "requestNotificationPermission" -> requestNotificationPermission(result)
        "openNotificationSettings" -> openNotificationSettings(result)
        else -> result.notImplemented()
      }
    }
  }

  private fun hasNotificationPermission(): Boolean {
    if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) {
      return false
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
      checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
      PackageManager.PERMISSION_GRANTED
    ) {
      return false
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      val manager = getSystemService(NotificationManager::class.java)
      if (manager.getNotificationChannel(BACKGROUND_SYNC_CHANNEL_ID)?.importance ==
        NotificationManager.IMPORTANCE_NONE
      ) {
        return false
      }
    }
    return true
  }

  private fun requestNotificationPermission(result: MethodChannel.Result) {
    if (hasNotificationPermission()) {
      result.success(true)
      return
    }
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
      checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
      PackageManager.PERMISSION_GRANTED
    ) {
      result.success(false)
      return
    }
    if (notificationPermissionResult != null) {
      result.error("REQUEST_IN_PROGRESS", "Notification permission request is already active", null)
      return
    }
    notificationPermissionResult = result
    requestPermissions(
      arrayOf(Manifest.permission.POST_NOTIFICATIONS),
      NOTIFICATION_PERMISSION_REQUEST_CODE
    )
  }

  private fun openNotificationSettings(result: MethodChannel.Result) {
    try {
      val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
          .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
      } else {
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
          .setData(Uri.fromParts("package", packageName, null))
      }
      startActivity(intent)
      result.success(null)
    } catch (error: Exception) {
      result.error("SETTINGS_UNAVAILABLE", error.message, null)
    }
  }

  override fun onRequestPermissionsResult(
    requestCode: Int,
    permissions: Array<out String>,
    grantResults: IntArray
  ) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
      val pendingResult = notificationPermissionResult
      notificationPermissionResult = null
      pendingResult?.success(hasNotificationPermission())
    }
  }

  private fun scanFile(path: String?, volumeName: String?, relativePath: String?, mimeType: String?) {
    // if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        // val values = ContentValues().apply {
        //     put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
        //     put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
        //     put(MediaStore.MediaColumns.IS_PENDING, 1)
        // }

        // val contentUri: Uri = MediaStore.Files.getContentUri(volumeName)
        // val itemUri = contentResolver.insert(contentUri, values)
        
        // values.clear()
        // values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        // contentResolver.update(itemUri!!, values, null, null)
        // } else {
            val mediaScanIntent = Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE)
            val file = File(path)
            val contentUri = Uri.fromFile(file)
            mediaScanIntent.data = contentUri
            sendBroadcast(mediaScanIntent)
        // }
  }

  private companion object {
    const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1001
    const val BACKGROUND_SYNC_CHANNEL_ID = "pho-background-sync"
  }
}
