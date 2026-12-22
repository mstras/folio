package com.strasserco.folio.ui.components

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.strasserco.folio.data.FolioApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.abs

object CoverBitmapCache {
    private val maxKb = (Runtime.getRuntime().maxMemory() / 1024 / 8).toInt().coerceIn(16 * 1024, 96 * 1024)
    private val lru = object : LruCache<String, Bitmap>(maxKb) {
        override fun sizeOf(key: String, value: Bitmap): Int = (value.byteCount / 1024).coerceAtLeast(1)
    }

    @Volatile private var generation: Int = 0

    fun clear() {
        generation++
        lru.evictAll()
    }

    fun get(key: String): Bitmap? = lru.get(key)

    fun putIfCurrent(gen: Int, key: String, bmp: Bitmap) {
        if (gen == generation) lru.put(key, bmp)
    }

    fun currentGeneration(): Int = generation
}

@Composable
fun BookCover(
    api: FolioApi?,
    path: String?,
    title: String,
    author: String = "",
    cacheGeneration: Int = 0,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 10.dp,
    aspectRatio: Float = 2f / 3f,
) {
    val cacheKey = remember(path, cacheGeneration, api?.baseUrl) {
        if (path.isNullOrBlank()) "" else "$cacheGeneration|${api?.baseUrl}|$path"
    }
    var bitmap by remember(cacheKey) { mutableStateOf(if (cacheKey.isNotEmpty()) CoverBitmapCache.get(cacheKey) else null) }

    LaunchedEffect(cacheKey, api) {
        if (bitmap != null || cacheKey.isEmpty() || api == null || path.isNullOrBlank()) return@LaunchedEffect
        val gen = CoverBitmapCache.currentGeneration()
        val decoded = withContext(Dispatchers.IO) {
            runCatching {
                val bytes = api.rawBytes(path)
                if (bytes.isEmpty()) return@runCatching null
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                var sample = 1
                while (bounds.outWidth / sample > 600 || bounds.outHeight / sample > 900) sample *= 2
                val opts = BitmapFactory.Options().apply { inSampleSize = sample }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
            }.getOrNull()
        }
        if (decoded != null) {
            CoverBitmapCache.putIfCurrent(gen, cacheKey, decoded)
            bitmap = decoded
        }
    }

    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .aspectRatio(aspectRatio)
            .clip(shape)
    ) {
        val bmp = bitmap
        if (bmp != null) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            val palette = remember(title) {
                val palettes = listOf(
                    Color(0xFF473620) to Color(0xFF2B2014),
                    Color(0xFF2F3A42) to Color(0xFF1A2228),
                    Color(0xFF3E2D38) to Color(0xFF241A21),
                    Color(0xFF2C3E34) to Color(0xFF19241E),
                    Color(0xFF4D3423) to Color(0xFF2B1C12),
                )
                palettes[abs(title.hashCode()) % palettes.size]
            }
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Brush.verticalGradient(listOf(palette.first, palette.second)))
                    .padding(10.dp),
                contentAlignment = Alignment.BottomStart,
            ) {
                Column {
                    Text(
                        text = title,
                        color = Color(0xFFF5EFE6),
                        fontFamily = FontFamily.Serif,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 13.sp,
                        lineHeight = 16.sp,
                        maxLines = 4,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (author.isNotBlank()) {
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = author,
                            color = Color(0xB3F5EFE6),
                            style = MaterialTheme.typography.labelSmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}
