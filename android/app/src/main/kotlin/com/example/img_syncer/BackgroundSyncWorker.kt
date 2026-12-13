package com.guevaraya.pho

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import run.Run

class BackgroundSyncWorker(
  context: Context,
  workerParams: WorkerParameters
) : CoroutineWorker(context, workerParams) {
  private val syncCompletion = CompletableDeferred<Boolean>()

  @Volatile
  private var backgroundSyncChannel: MethodChannel? = null

  @Volatile
  private var flutterEngine: FlutterEngine? = null

  override suspend fun doWork(): Result {
    return try {
      setForeground(createForegroundInfo())
      startFlutterEngine()
      if (syncCompletion.await()) {
        Result.success()
      } else {
        Result.retry()
      }
    } catch (error: CancellationException) {
      withContext(NonCancellable + Dispatchers.Main.immediate) {
        backgroundSyncChannel?.invokeMethod("cancel", null)
        delay(100)
      }
      throw error
    } catch (error: Exception) {
      Log.e(TAG, "Background sync worker failed", error)
      Result.retry()
    } finally {
      withContext(NonCancellable + Dispatchers.Main.immediate) {
        backgroundSyncChannel?.setMethodCallHandler(null)
        flutterEngine?.destroy()
        backgroundSyncChannel = null
        flutterEngine = null
      }
    }
  }

  private suspend fun startFlutterEngine() {
    withContext(Dispatchers.Main.immediate) {
      val loader = FlutterInjector.instance().flutterLoader()
      loader.startInitialization(applicationContext)
      loader.ensureInitializationComplete(applicationContext, null)

      val engine = FlutterEngine(applicationContext)
      flutterEngine = engine

      MethodChannel(
        engine.dartExecutor.binaryMessenger,
        "com.guevaraya.img_syncer/RunGrpcServer"
      ).setMethodCallHandler { call, result ->
        if (call.method != "RunGrpcServer") {
          result.notImplemented()
        } else {
          try {
            result.success(Run.runGrpcServer())
          } catch (error: Exception) {
            Log.e(TAG, "Failed to start the embedded gRPC server", error)
            result.error("SERVER_START_FAILED", error.message, null)
          }
        }
      }

      val syncChannel = MethodChannel(
        engine.dartExecutor.binaryMessenger,
        "com.guevaraya.img_syncer/backgroundSync"
      )
      backgroundSyncChannel = syncChannel
      syncChannel.setMethodCallHandler { call, result ->
        when (call.method) {
          "complete" -> {
            val success = call.arguments as? Boolean
            if (success == null) {
              result.error("INVALID_ARGS", "Missing sync result", null)
            } else {
              result.success(null)
              syncCompletion.complete(success)
            }
          }
          "progress" -> updateNotification(call.arguments, result)
          else -> result.notImplemented()
        }
      }

      engine.dartExecutor.executeDartEntrypoint(
        DartExecutor.DartEntrypoint(
          loader.findAppBundlePath(),
          "package:img_syncer/background_sync_entrypoint.dart",
          "backgroundSyncEntrypoint"
        )
      )
    }
  }

  private fun updateNotification(arguments: Any?, result: MethodChannel.Result) {
    val progress = arguments as? Map<*, *>
    val completed = (progress?.get("completed") as? Number)?.toInt()
    val total = (progress?.get("total") as? Number)?.toInt()
    val failed = (progress?.get("failed") as? Number)?.toInt()
    if (completed == null || total == null || failed == null ||
      completed < 0 || total < 0 || failed < 0
    ) {
      result.error("INVALID_ARGS", "Invalid background sync progress", null)
      return
    }

    try {
      val notificationManager = applicationContext.getSystemService(
        Context.NOTIFICATION_SERVICE
      ) as NotificationManager
      notificationManager.notify(
        NOTIFICATION_ID, createNotification(completed, total, failed)
      )
      result.success(null)
    } catch (error: Exception) {
      Log.e(TAG, "Failed to update background sync notification", error)
      result.error("NOTIFICATION_UPDATE_FAILED", error.message, null)
    }
  }

  private fun createForegroundInfo(
    completed: Int? = null,
    total: Int? = null,
    failed: Int = 0
  ): ForegroundInfo {
    val notification = createNotification(completed, total, failed)
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      ForegroundInfo(
        NOTIFICATION_ID,
        notification,
        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
      )
    } else {
      ForegroundInfo(NOTIFICATION_ID, notification)
    }
  }

  private fun createNotification(
    completed: Int? = null,
    total: Int? = null,
    failed: Int = 0
  ): Notification {
    val channelId = "pho-background-sync"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      val notificationManager = applicationContext.getSystemService(
        Context.NOTIFICATION_SERVICE
      ) as NotificationManager
      if (notificationManager.getNotificationChannel(channelId) == null) {
        notificationManager.createNotificationChannel(
          NotificationChannel(
            channelId,
            applicationContext.getString(R.string.background_sync_notification_channel),
            NotificationManager.IMPORTANCE_LOW
          )
        )
      }
    }

      val contentText = when {
        completed == null || total == null ->
          applicationContext.getString(R.string.background_sync_notification_body)
        total == 0 ->
          applicationContext.getString(R.string.background_sync_notification_no_photos)
        else ->
          applicationContext.getString(
            R.string.background_sync_notification_progress,
            completed.coerceAtMost(total),
            total,
            failed
          )
      }
      val maxProgress = total ?: 0
      val currentProgress = if (maxProgress > 0) {
        (completed ?: 0).coerceIn(0, maxProgress)
      } else {
        0
      }
      val notification = NotificationCompat.Builder(applicationContext, channelId)
      .setSmallIcon(android.R.drawable.stat_sys_upload)
      .setContentTitle(
        applicationContext.getString(R.string.background_sync_notification_title)
      )
        .setContentText(contentText)
        .setProgress(maxProgress, currentProgress, total == null)
      .setOngoing(true)
      .setOnlyAlertOnce(true)
        .setCategory(NotificationCompat.CATEGORY_PROGRESS)
      .build()
    return notification
  }

  private companion object {
    const val TAG = "PhoBackgroundSync"
    const val NOTIFICATION_ID = 1001
  }
}
