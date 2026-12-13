package com.guevaraya.pho

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequest
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

internal object BackgroundSyncScheduler {
  private const val UNIQUE_WORK_NAME = "pho-background-sync"
  private const val IMMEDIATE_WORK_NAME = "pho-background-sync-on-background"

  fun schedule(context: Context, intervalMinutes: Int, wifiOnly: Boolean) {
    val minIntervalMinutes =
      TimeUnit.MILLISECONDS.toMinutes(PeriodicWorkRequest.MIN_PERIODIC_INTERVAL_MILLIS)
    val interval = maxOf(intervalMinutes.toLong(), minIntervalMinutes)
    val constraints = createConstraints(wifiOnly)
    val request = PeriodicWorkRequestBuilder<BackgroundSyncWorker>(
      interval,
      TimeUnit.MINUTES
    )
      .setConstraints(constraints)
      .build()

    WorkManager.getInstance(context).enqueueUniquePeriodicWork(
      UNIQUE_WORK_NAME,
      ExistingPeriodicWorkPolicy.UPDATE,
      request
    )
  }

  fun scheduleImmediately(context: Context, wifiOnly: Boolean) {
    val request = OneTimeWorkRequestBuilder<BackgroundSyncWorker>()
      .setConstraints(createConstraints(wifiOnly))
      .build()
    WorkManager.getInstance(context).enqueueUniqueWork(
      IMMEDIATE_WORK_NAME,
      ExistingWorkPolicy.KEEP,
      request
    )
  }

  private fun createConstraints(wifiOnly: Boolean): Constraints {
    return Constraints.Builder()
      .setRequiredNetworkType(
        if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED
      )
      .build()
  }

  fun cancel(context: Context) {
    WorkManager.getInstance(context).cancelUniqueWork(UNIQUE_WORK_NAME)
    WorkManager.getInstance(context).cancelUniqueWork(IMMEDIATE_WORK_NAME)
  }
}
