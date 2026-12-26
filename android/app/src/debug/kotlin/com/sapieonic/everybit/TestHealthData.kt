package com.sapieonic.everybit

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.HeartRateVariabilityRmssdRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.RespiratoryRateRecord
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.metadata.Device
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.Length
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import kotlin.concurrent.thread
import kotlin.math.sin
import kotlin.reflect.KClass
import kotlinx.coroutines.runBlocking

/**
 * Writes made-up Fitbit-like records into Health Connect, to try the sync on an emulator. This file,
 * its library and the write permissions exist only in development builds (src/debug). Only adb can
 * call it.
 *
 *     P=com.sapieonic.everybit.dev
 *     for k in STEPS DISTANCE EXERCISE SLEEP HEART_RATE RESTING_HEART_RATE \
 *         HEART_RATE_VARIABILITY RESPIRATORY_RATE; do
 *       adb shell pm grant $P android.permission.health.WRITE_$k; done
 *     adb shell am broadcast -n $P/com.sapieonic.everybit.TestHealthData --es do add --ei days 5
 *
 * Android stops it after a minute. On a slow emulator, add a few days at a time: `--ei from 5`
 * leaves out the last five.
 *
 * Instead of `add`: `edit` changes yesterday's 10:00 steps to 4321, `delete` removes the last night,
 * `clear` removes everything it wrote. The answer appears after "data=". The records come from
 * "Everybit dev", so choose that app on the Data screen.
 */
class TestHealthData : BroadcastReceiver() {
    private val zone = ZoneId.systemDefault()
    private val now = Instant.now()
    private val today = LocalDate.now(zone)

    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val what = intent.getStringExtra("do")
        val days = intent.getIntExtra("days", 5).coerceIn(1, 60)
        val from = intent.getIntExtra("from", 0).coerceIn(0, 400)
        val pending = goAsync()
        thread {
            pending.resultData = try {
                runBlocking { run(HealthConnectClient.getOrCreate(app), what, from, days) }
            } catch (e: Exception) {
                "Failed: $e"
            }
            pending.finish()
        }
    }

    private suspend fun run(client: HealthConnectClient, what: String?, from: Int, days: Int): String {
        when (what) {
            "add" -> {
                val all = (from until from + days).flatMap { day(today.minusDays(it.toLong())) }
                // One call can carry only so much, and heart rate is large.
                all.chunked(20).forEach { client.insertRecords(it) }
                return "Added ${all.size} records"
            }
            // The same ID with a higher version replaces the record.
            "edit" -> client.insertRecords(
                listOf(steps(today.minusDays(1), 10, 4321, version = now.epochSecond)),
            )
            "delete" -> client.deleteRecords(
                SleepSessionRecord::class, emptyList(), listOf("sleep-$today"),
            )
            "clear" -> kinds.forEach {
                client.deleteRecords(
                    it,
                    TimeRangeFilter.before(now.plus(Duration.ofDays(1))),
                )
            }
            else -> return "Use --es do add, edit, delete or clear"
        }
        return "Done: $what"
    }

    private val kinds: List<KClass<out Record>> = listOf(
        StepsRecord::class, DistanceRecord::class, ExerciseSessionRecord::class,
        SleepSessionRecord::class, HeartRateRecord::class, RestingHeartRateRecord::class,
        HeartRateVariabilityRmssdRecord::class, RespiratoryRateRecord::class,
    )

    private fun at(date: LocalDate, hour: Int, minute: Int = 0): Instant =
        LocalDateTime.of(date, LocalTime.of(hour, minute)).atZone(zone).toInstant()

    private fun offset(at: Instant) = zone.rules.getOffset(at)

    private fun watch(id: String, version: Long = 1) = Metadata.autoRecorded(
        device = Device(type = Device.TYPE_WATCH), clientRecordId = id, clientRecordVersion = version,
    )

    /** One day with the night before it, up to now. */
    private fun day(date: LocalDate): List<Record> = buildList {
        val seed = date.dayOfMonth
        // The library refuses even to make a record that starts later than now.
        fun past(start: Instant, record: () -> Record) {
            if (start < now) add(record())
        }
        past(at(date.minusDays(1), 23, 10)) { night(date, seed) }
        for (hour in 8..21) past(at(date, hour)) { steps(date, hour, 200L + (seed * 37 + hour * 113) % 700) }
        past(at(date, 23)) { steps(date, 23, 90, length = 90) }
        for (hour in 0..23) past(at(date, hour)) { heartRate(date, hour, seed) }
        val wake = at(date, 7)
        past(wake) { RestingHeartRateRecord(wake, offset(wake), 56L + seed % 5, watch("resting-$date")) }
        // A reading before midnight and one after it, both from the same night.
        for ((name, time) in listOf(
            "late" to at(date.minusDays(1), 23, 40), "early" to at(date, 4, 30),
        )) {
            past(time) { HeartRateVariabilityRmssdRecord(time, offset(time), 38.0 + seed % 9, watch("hrv-$name-$date")) }
            past(time) { RespiratoryRateRecord(time, offset(time), 14.0 + seed % 3, watch("breath-$name-$date")) }
        }
        if (date == today.minusDays(1)) {
            val start = at(date, 18)
            val end = at(date, 18, 40)
            add(
                ExerciseSessionRecord(
                    startTime = start, startZoneOffset = offset(start),
                    endTime = end, endZoneOffset = offset(end),
                    metadata = watch("walk-$date"),
                    exerciseType = ExerciseSessionRecord.EXERCISE_TYPE_WALKING,
                ),
            )
            add(
                DistanceRecord(
                    start, offset(start), end, offset(end), Length.meters(3100.0), watch("distance-$date"),
                ),
            )
        }
    }.filter { endOf(it) <= now }

    private fun endOf(r: Record): Instant = when (r) {
        is StepsRecord -> r.endTime
        is DistanceRecord -> r.endTime
        is SleepSessionRecord -> r.endTime
        is HeartRateRecord -> r.endTime
        is ExerciseSessionRecord -> r.endTime
        is RestingHeartRateRecord -> r.time
        is HeartRateVariabilityRmssdRecord -> r.time
        is RespiratoryRateRecord -> r.time
        else -> Instant.MAX
    }

    /** The late one, from 23:00 with 90 minutes, crosses midnight. */
    private fun steps(date: LocalDate, hour: Int, count: Long, length: Long = 50, version: Long = 1): StepsRecord {
        val start = at(date, hour)
        val end = start.plus(Duration.ofMinutes(length))
        return StepsRecord(start, offset(start), end, offset(end), count, watch("steps-$date-$hour", version))
    }

    private fun heartRate(date: LocalDate, hour: Int, seed: Int): HeartRateRecord {
        val start = at(date, hour)
        val base = if (hour in 0..6) 56 else if (hour == 18) 105 else 74
        // Every 5 seconds, as dense as a Fitbit gets.
        val samples = (0 until 719).map {
            HeartRateRecord.Sample(start.plusSeconds(it * 5L), (base + seed % 4 + 6 * sin(it / 40.0)).toLong())
        }
        val end = samples.last().time.plusSeconds(1)
        return HeartRateRecord(start, offset(start), end, offset(end), samples, watch("heart-$date-$hour"))
    }

    private fun night(date: LocalDate, seed: Int): SleepSessionRecord {
        val start = at(date.minusDays(1), 23, 10)
        var time = start
        val stages = buildList {
            fun stage(type: Int, minutes: Int) {
                val end = time.plus(Duration.ofMinutes(minutes.toLong()))
                add(SleepSessionRecord.Stage(time, end, type))
                time = end
            }
            stage(SleepSessionRecord.STAGE_TYPE_AWAKE, 8)
            repeat(4) {
                stage(SleepSessionRecord.STAGE_TYPE_LIGHT, 40 + seed % 7)
                stage(SleepSessionRecord.STAGE_TYPE_DEEP, 30 - it * 6)
                stage(SleepSessionRecord.STAGE_TYPE_LIGHT, 15)
                stage(SleepSessionRecord.STAGE_TYPE_REM, 12 + it * 7)
                stage(SleepSessionRecord.STAGE_TYPE_AWAKE, 3)
            }
        }
        return SleepSessionRecord(
            startTime = start, startZoneOffset = offset(start),
            endTime = time, endZoneOffset = offset(time),
            metadata = watch("sleep-$date"), stages = stages,
        )
    }
}
