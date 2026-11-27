package com.classday.app.platform

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import com.classday.app.BuildConfig
import com.classday.app.core.GradeScheme
import com.classday.app.core.GradeSchemeParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL

/**
 * Gemini 多模态识别与课程名互译客户端（Android 唯一入口）。
 * 密钥仅从 BuildConfig（构建环境变量 / local.properties）或本地缓存读取，不在界面暴露配置框。
 */
object GeminiClient {
    private const val PREFS_NAME = "classday_ai_internal"
    private const val KEY_PREF = "gemini_api_key"
    private val MODELS = listOf("gemini-3.1-flash-lite", "gemini-3.5-flash-lite")

    fun apiKey(context: Context): String {
        val builtIn = BuildConfig.GEMINI_API_KEY.trim()
        if (builtIn.isNotEmpty()) return builtIn
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_PREF, "")?.trim().orEmpty()
    }

    fun containsChinese(text: String): Boolean =
        text.any { ch -> ch.code in 0x4E00..0x9FFF }

    /** 将相册图片缩放至长边 <= 1568 并压缩为 JPEG。 */
    suspend fun prepareJpeg(context: Context, uri: Uri): ByteArray? = withContext(Dispatchers.IO) {
        try {
            val raw = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return@withContext null
            val bitmap = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: return@withContext null
            val longest = maxOf(bitmap.width, bitmap.height)
            val scaled = if (longest > 1568) {
                val ratio = 1568.0 / longest
                val w = (bitmap.width * ratio).toInt().coerceAtLeast(1)
                val h = (bitmap.height * ratio).toInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(bitmap, w, h, true)
            } else {
                bitmap
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
            out.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    suspend fun recognizeGradeRule(
        context: Context,
        userText: String?,
        jpegBytes: ByteArray?,
        existingScheme: GradeScheme?,
    ): Result<GradeScheme> = withContext(Dispatchers.IO) {
        val key = apiKey(context)
        if (key.isEmpty()) {
            return@withContext Result.failure(IllegalStateException("AI 服务尚未配置密钥，请先完成 API 配置。"))
        }
        val existingDesc = if (existingScheme != null && existingScheme.components.isNotEmpty()) {
            val comps = existingScheme.components.joinToString("、") { comp ->
                val w = existingScheme.branches.firstOrNull()?.firstOrNull { it.componentID == comp.id }?.weight ?: 0.0
                val pct = (w * 100).toInt()
                "${comp.name}(${pct}%)"
            }
            "\n当前已有的成绩构成（如用户在微调或补充，请在此基础上修改保留）：满分 ${existingScheme.scale}，构成：$comps"
        } else {
            ""
        }
        val prompt = buildString {
            append(
                """
                你是课程成绩构成规则识别器。根据用户发送的文字描述和/或评分规则截图，提取出该课程的成绩构成与计算规则，只输出一个 JSON 对象，不要输出任何其他文字。
                格式：
                {"scale": 满分数字, "passingScore": 及格总分数字, "summary": "一句话中文构成说明", "components": ["分项名", ...], "minimums": {"分项名": 单项最低分}, "branches": [[{"component": "分项名", "weight": 小数权重}, ...]]}
                规则：
                - scale 是总成绩满分：20 分制填 20，百分制填 100（默认 100）。
                - passingScore 是总分及格线（如 100 分制填 60，20 分制填 10，若未提及可按常规填写或省略）。
                - components 是各成绩构成项名称（如 期中、期末、项目、平时作业），尽量简洁明确。
                - minimums 仅在规则明确要求某项必须达到最低分才及格时填写，否则填 {}。
                - branches 是计算公式：常规加权平均只有 1 条；若存在取最高（max）、期末替代期中、补考等情况，列出每条候选算法，总分取最高条。
                - weight 用 0 到 1 的小数（如 30% 写 0.3），同一条内权重之和必须为 1。
                """.trimIndent(),
            )
            append(existingDesc)
            val cleanUser = userText?.trim().orEmpty()
            if (cleanUser.isNotEmpty()) {
                append("\n\n用户输入：\n")
                append(cleanUser)
            }
        }
        val parts = JSONArray().apply {
            put(JSONObject().put("text", prompt))
            if (jpegBytes != null) {
                put(
                    JSONObject().put(
                        "inlineData",
                        JSONObject()
                            .put("mimeType", "image/jpeg")
                            .put("data", Base64.encodeToString(jpegBytes, Base64.NO_WRAP)),
                    ),
                )
            }
        }
        val raw = callGemini(parts, key).getOrElse { return@withContext Result.failure(it) }
        val parsed = GradeSchemeParser.parse(raw)
            ?: return@withContext Result.failure(IllegalArgumentException("未能识别出成绩构成，请换更清晰的描述或截图重试。"))
        val mergedScores = if (existingScheme != null) {
            val oldByName = existingScheme.components.associate { it.name.trim().lowercase() to it.id }
            buildMap {
                for (comp in parsed.components) {
                    val oldId = oldByName[comp.name.trim().lowercase()] ?: continue
                    val oldScore = existingScheme.scores[oldId] ?: continue
                    put(comp.id, oldScore.coerceIn(0.0, parsed.scale))
                }
            }
        } else {
            emptyMap()
        }
        Result.success(parsed.copy(scores = mergedScores))
    }

    suspend fun translateCourseName(context: Context, name: String): Result<Pair<String, String>> = withContext(Dispatchers.IO) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return@withContext Result.failure(IllegalArgumentException("请先填写课程名称"))
        val key = apiKey(context)
        if (key.isEmpty()) {
            return@withContext Result.failure(IllegalStateException("AI 服务尚未配置密钥，请先完成 API 配置。"))
        }
        val prompt = """
            你是高校课程名称中英互译专家。把下面的课程名称同时翻译/规范化为准确自然的简体中文课程名与标准英文课程名，只输出一个 JSON 对象，不要输出任何其他文字。
            格式：{"zh": "中文课程名", "en": "English Course Name"}
            原课程名：$trimmed
        """.trimIndent()
        val parts = JSONArray().put(JSONObject().put("text", prompt))
        val raw = callGemini(parts, key).getOrElse { return@withContext Result.failure(it) }
        val start = raw.indexOf('{')
        val end = raw.lastIndexOf('}')
        if (start < 0 || end <= start) {
            return@withContext Result.failure(IllegalStateException("翻译返回格式异常，请稍后再试"))
        }
        val obj = try {
            JSONObject(raw.substring(start, end + 1))
        } catch (_: Exception) {
            return@withContext Result.failure(IllegalStateException("翻译返回格式异常，请稍后再试"))
        }
        val zh = obj.optString("zh", "").trim()
        val en = obj.optString("en", "").trim()
        if (zh.isEmpty() || en.isEmpty()) {
            return@withContext Result.failure(IllegalStateException("翻译结果不完整，请重试"))
        }
        Result.success(zh to en)
    }

    private fun callGemini(parts: JSONArray, apiKey: String): Result<String> {
        val body = JSONObject()
            .put("contents", JSONArray().put(JSONObject().put("parts", parts)))
            .put(
                "generationConfig",
                JSONObject()
                    .put("responseMimeType", "application/json")
                    .put("temperature", 0.1),
            )
            .toString()

        var lastError: Exception = IllegalStateException("识别服务没有返回内容")
        for ((index, model) in MODELS.withIndex()) {
            val url = URL("https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 15000
                readTimeout = 30000
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=UTF-8")
            }
            try {
                conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                val code = conn.responseCode
                if (code != 200) {
                    if (code == 404 && index < MODELS.lastIndex) {
                        lastError = IllegalStateException("模型不可用（$code）")
                        continue
                    }
                    return Result.failure(IllegalStateException("识别服务暂时不可用（HTTP $code）"))
                }
                val resp = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                val root = JSONObject(resp)
                val text = root.optJSONArray("candidates")
                    ?.optJSONObject(0)
                    ?.optJSONObject("content")
                    ?.optJSONArray("parts")
                    ?.optJSONObject(0)
                    ?.optString("text", "")
                    .orEmpty()
                if (text.isEmpty()) return Result.failure(IllegalStateException("识别服务没有返回内容"))
                return Result.success(text)
            } catch (e: Exception) {
                lastError = e
                if (index == MODELS.lastIndex) return Result.failure(e)
            } finally {
                conn.disconnect()
            }
        }
        return Result.failure(lastError)
    }
}
