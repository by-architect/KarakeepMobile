package com.byarchitect.linkstow

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.nio.ByteBuffer

/** Copy the original samples and their timestamps into one local MP4. */
internal fun combineTracks(video: String, audio: String, output: String) {
    val picture = MediaExtractor()
    val sound = MediaExtractor()
    try {
        val videoFormat = picture.select(video, "video/")
        val audioFormat = sound.select(audio, "audio/")
        val writer = MediaMuxer(output, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            val videoIndex = writer.addTrack(videoFormat)
            val audioIndex = writer.addTrack(audioFormat)
            if (videoFormat.containsKey(MediaFormat.KEY_ROTATION)) {
                writer.setOrientationHint(videoFormat.getInteger(MediaFormat.KEY_ROTATION))
            }
            writer.start()
            val buffer = ByteBuffer.allocateDirect(4 * 1024 * 1024)
            val info = MediaCodec.BufferInfo()
            // AAC priming samples can start before zero. Shift both tracks equally.
            val start = minOf(0L, picture.sampleTime, sound.sampleTime)
            while (picture.sampleTrackIndex >= 0 || sound.sampleTrackIndex >= 0) {
                val useVideo = sound.sampleTrackIndex < 0 ||
                    (picture.sampleTrackIndex >= 0 && picture.sampleTime <= sound.sampleTime)
                val source = if (useVideo) picture else sound
                val index = if (useVideo) videoIndex else audioIndex
                check(source.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED == 0)
                buffer.clear()
                val size = source.readSampleData(buffer, 0)
                check(size in 1..buffer.capacity())
                val key = source.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                val flags = if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                info.set(0, size, source.sampleTime - start, flags)
                writer.writeSampleData(index, buffer, info)
                source.advance()
            }
            writer.stop()
        } finally {
            writer.release()
        }
    } finally {
        picture.release()
        sound.release()
    }
}

private fun MediaExtractor.select(path: String, prefix: String): MediaFormat {
    setDataSource(path)
    val index = (0 until trackCount).first {
        getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith(prefix) == true
    }
    selectTrack(index)
    check(sampleTrackIndex >= 0)
    return getTrackFormat(index)
}
