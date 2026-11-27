package com.classday.app.ui

import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.classday.app.core.FinalScorePrediction
import com.classday.app.core.GradeComponent
import com.classday.app.core.GradeScheme
import com.classday.app.core.GradeTerm
import com.classday.app.core.MissingPredictionStatus
import com.classday.app.platform.GeminiClient
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.math.ceil

private enum class GradeTargetPreset { PASS, GOOD80, EXCELLENT90, CUSTOM }

/**
 * 成绩录入与构成编辑：
 * 1. ChatGPT 手机端风格聊天框（文字 + 图片 -> Gemini 识别成绩构成）
 * 2. 下方显示识别出来的各成绩构成栏（可直接录分，也可点「编辑规则」手动改）
 * 3. 自动算总分与未填项最低达标分预测
 */
@Composable
fun GradeSchemeEditor(
    courseName: String = "",
    initial: GradeScheme?,
    onSave: (GradeScheme) -> Unit,
) {
    val palette = rememberIosPalette()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var scheme by remember(initial) { mutableStateOf(initial ?: GradeScheme()) }
    val scoreDrafts = remember(initial) {
        mutableStateMapOf<String, String>().apply {
            initial?.components?.forEach { comp ->
                initial.scores[comp.id]?.let { put(comp.id, numText(it)) }
            }
        }
    }
    var passingDraft by remember(initial) {
        mutableStateOf(initial?.passingScore?.let { numText(it) }.orEmpty())
    }
    var editingRules by remember { mutableStateOf(false) }

    var chatInput by remember { mutableStateOf("") }
    var pickedJpeg by remember { mutableStateOf<ByteArray?>(null) }
    var aiBusy by remember { mutableStateOf(false) }
    var aiFeedback by remember { mutableStateOf<String?>(null) }
    var aiError by remember { mutableStateOf<String?>(null) }

    var targetPreset by remember { mutableStateOf(GradeTargetPreset.PASS) }
    var customTargetText by remember { mutableStateOf("") }

    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            pickedJpeg = GeminiClient.prepareJpeg(context, uri)
        }
    }

    fun syncDrafts(next: GradeScheme) {
        scoreDrafts.clear()
        next.components.forEach { comp ->
            next.scores[comp.id]?.let { scoreDrafts[comp.id] = numText(it) }
        }
        passingDraft = next.passingScore?.let { numText(it) }.orEmpty()
    }

    fun updateScore(id: String, raw: String) {
        scoreDrafts[id] = raw
        val trimmed = raw.trim()
        val nextScores = if (trimmed.isEmpty()) {
            scheme.scores - id
        } else {
            val v = trimmed.toDoubleOrNull()
            if (v != null && v.isFinite()) scheme.scores + (id to v.coerceIn(0.0, scheme.scale)) else scheme.scores
        }
        scheme = scheme.copy(scores = nextScores)
    }

    fun updateComponentName(id: String, name: String) {
        scheme = scheme.copy(components = scheme.components.map { if (it.id == id) it.copy(name = name) else it })
    }

    fun primaryWeight(id: String): Double =
        (scheme.branches.firstOrNull()?.firstOrNull { it.componentID == id }?.weight ?: 0.0) * 100.0

    fun updatePrimaryWeight(id: String, raw: String) {
        val pct = raw.toDoubleOrNull() ?: 0.0
        val weight = (pct / 100.0).coerceAtLeast(0.0)
        val branches = scheme.branches.toMutableList()
        if (branches.isEmpty()) branches.add(emptyList())
        val first = branches[0].toMutableList()
        val idx = first.indexOfFirst { it.componentID == id }
        if (idx >= 0) first[idx] = first[idx].copy(weight = weight) else first.add(GradeTerm(id, weight))
        branches[0] = first
        scheme = scheme.copy(branches = branches)
    }

    fun updateMinimum(id: String, raw: String) {
        val v = raw.trim().toDoubleOrNull()
        scheme = scheme.copy(minimums = if (v == null || v <= 0.0) scheme.minimums - id else scheme.minimums + (id to v))
    }

    fun addComponent() {
        val comp = GradeComponent(UUID.randomUUID().toString(), "构成项${scheme.components.size + 1}")
        val branches = scheme.branches.toMutableList()
        if (branches.isEmpty()) branches.add(emptyList())
        branches[0] = branches[0] + GradeTerm(comp.id, 0.0)
        scheme = scheme.copy(components = scheme.components + comp, branches = branches)
    }

    fun removeComponent(id: String) {
        scoreDrafts.remove(id)
        scheme = scheme.copy(
            components = scheme.components.filter { it.id != id },
            scores = scheme.scores - id,
            minimums = scheme.minimums - id,
            branches = scheme.branches.map { branch -> branch.filter { it.componentID != id } },
        )
    }

    fun startManualTemplate() {
        val next = defaultScheme(100.0)
        scheme = next
        syncDrafts(next)
        editingRules = true
    }

    fun sendToGemini() {
        val text = chatInput.trim()
        val img = pickedJpeg
        if ((text.isEmpty() && img == null) || aiBusy) return
        aiBusy = true
        aiError = null
        aiFeedback = null
        scope.launch {
            GeminiClient.recognizeGradeRule(
                context = context,
                userText = text.ifEmpty { null },
                jpegBytes = img,
                existingScheme = scheme.components.takeIf { it.isNotEmpty() }?.let { scheme },
            ).onSuccess { recognized ->
                scheme = recognized
                syncDrafts(recognized)
                chatInput = ""
                pickedJpeg = null
                val summary = recognized.ruleSummary ?: branchText(recognized, recognized.branches.firstOrNull().orEmpty())
                aiFeedback = "已生成 ${recognized.components.size} 项成绩构成（${numText(recognized.scale)} 分制）：$summary"
            }.onFailure { err ->
                aiError = err.message ?: "识别失败，请换更清晰的描述或截图重试。"
            }
            aiBusy = false
        }
    }

    val activeTargetScore = when (targetPreset) {
        GradeTargetPreset.PASS -> scheme.effectivePassingScore
        GradeTargetPreset.GOOD80 -> scheme.scale * 0.8
        GradeTargetPreset.EXCELLENT90 -> scheme.scale * 0.9
        GradeTargetPreset.CUSTOM -> customTargetText.trim().toDoubleOrNull()?.coerceIn(0.0, scheme.scale) ?: scheme.effectivePassingScore
    }
    val prediction = FinalScorePrediction.predictMissing(scheme, activeTargetScore)

    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        // 1. ChatGPT 手机端风格聊天输入框（支持文字 + 选图）
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(24.dp))
                .background(palette.elevated)
                .border(1.dp, palette.line, RoundedCornerShape(24.dp))
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            pickedJpeg?.let { bytes ->
                val bmp = remember(bytes) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() }
                if (bmp != null) {
                    Box(modifier = Modifier.padding(start = 4.dp, top = 2.dp)) {
                        Image(
                            bitmap = bmp,
                            contentDescription = "已选规则图片",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.size(68.dp).clip(RoundedCornerShape(12.dp)),
                        )
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .size(22.dp)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.65f))
                                .clickable { pickedJpeg = null },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("×", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(palette.card)
                        .clickable { imagePicker.launch("image/*") },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Add, contentDescription = "添加评分规则图片", tint = palette.ink)
                }

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .padding(vertical = 8.dp),
                ) {
                    if (chatInput.isEmpty()) {
                        Text(
                            text = if (courseName.isBlank()) "输入或贴上评分规则，或点 + 传图…" else "描述「$courseName」成绩构成或点 + 传图…",
                            color = palette.secondary,
                            fontSize = 14.5.sp,
                        )
                    }
                    BasicTextField(
                        value = chatInput,
                        onValueChange = { chatInput = it },
                        textStyle = TextStyle(color = palette.ink, fontSize = 15.sp),
                        cursorBrush = SolidColor(palette.accent),
                        maxLines = 5,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }

                val canSend = !aiBusy && (chatInput.isNotBlank() || pickedJpeg != null)
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(if (canSend) palette.accent else palette.secondary.copy(alpha = 0.3f))
                        .clickable(enabled = canSend) { sendToGemini() },
                    contentAlignment = Alignment.Center,
                ) {
                    if (aiBusy) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), color = Color.White, strokeWidth = 2.dp)
                    } else {
                        Text("↑", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Black)
                    }
                }
            }
        }

        aiFeedback?.let { msg ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(palette.elevated)
                    .padding(12.dp),
            ) {
                Text("✨ $msg", color = palette.ink, fontSize = 13.sp)
            }
        }
        aiError?.let { err ->
            Text(err, color = MaterialTheme.colorScheme.error, fontSize = 12.5.sp)
        }

        // 2. 识别出的成绩构成栏（或空态引导）
        if (scheme.components.isEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(palette.elevated)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "在上方聊天框发文字或评分截图（例如「期中 30%、期末 50%、项目 20%」），AI 会自动生成对应的成绩录入栏。",
                    color = palette.secondary,
                    fontSize = 13.5.sp,
                )
                TextButton(onClick = { startManualTemplate() }) {
                    Text("手动创建成绩构成")
                }
            }
        } else {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column {
                    Text("成绩构成", color = palette.ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                    Text(
                        "${numText(scheme.scale)} 分制 · 及格 ${numText(scheme.effectivePassingScore)} 分",
                        color = palette.secondary,
                        fontSize = 12.sp,
                    )
                }
                TextButton(onClick = { editingRules = !editingRules }) {
                    Text(if (editingRules) "完成" else "编辑规则")
                }
            }

            if (editingRules) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(palette.elevated)
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = scheme.scale == 100.0, onClick = { scheme = scheme.copy(scale = 100.0) }, label = { Text("100 分制") })
                        FilterChip(selected = scheme.scale == 20.0, onClick = { scheme = scheme.copy(scale = 20.0) }, label = { Text("20 分制") })
                    }
                    OutlinedTextField(
                        value = passingDraft,
                        onValueChange = { raw ->
                            passingDraft = raw
                            val v = raw.trim().toDoubleOrNull()
                            scheme = scheme.copy(passingScore = if (v != null && v > 0.0) v else null)
                        },
                        label = { Text("及格总分（默认 ${numText(if (scheme.scale <= 20.0001) scheme.scale * 0.5 else scheme.scale * 0.6)}）") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            scheme.components.forEach { component ->
                val wPct = primaryWeight(component.id)
                val minReq = scheme.minimums[component.id]
                val recorded = scheme.scores[component.id]

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(palette.elevated)
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (editingRules) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            OutlinedTextField(
                                value = component.name,
                                onValueChange = { updateComponentName(component.id, it) },
                                label = { Text("分项名") },
                                singleLine = true,
                                modifier = Modifier.weight(1f),
                            )
                            if (scheme.components.size > 1) {
                                TextButton(onClick = { removeComponent(component.id) }) {
                                    Text("删除", color = MaterialTheme.colorScheme.error)
                                }
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = if (wPct == 0.0) "" else numText(wPct),
                                onValueChange = { updatePrimaryWeight(component.id, it) },
                                label = { Text("占比 %") },
                                singleLine = true,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                                modifier = Modifier.weight(1f),
                            )
                            OutlinedTextField(
                                value = minReq?.let { numText(it) }.orEmpty(),
                                onValueChange = { updateMinimum(component.id, it) },
                                label = { Text("最低分（可选）") },
                                singleLine = true,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                                modifier = Modifier.weight(1f),
                            )
                        }
                    } else {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(component.name, color = palette.ink, fontSize = 15.5.sp, fontWeight = FontWeight.Bold)
                            if (wPct > 0.0) {
                                Text(
                                    "占 ${numText(wPct)}%",
                                    color = palette.accent,
                                    fontSize = 11.5.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(99.dp))
                                        .background(palette.card)
                                        .padding(horizontal = 8.dp, vertical = 2.dp),
                                )
                            }
                            minReq?.let {
                                Text(
                                    "最低 ${numText(it)}",
                                    color = Color(0xFFD97706),
                                    fontSize = 11.5.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        OutlinedTextField(
                            value = scoreDrafts[component.id].orEmpty(),
                            onValueChange = { updateScore(component.id, it) },
                            label = { Text("输入${component.name}成绩（未考可留空）") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                            modifier = Modifier.weight(1f),
                        )
                        Text("/ ${numText(scheme.scale)}", color = palette.secondary, fontSize = 13.sp)
                    }

                    if (recorded != null && minReq != null && recorded + 1e-9 < minReq) {
                        Text("⚠ 低于单项最低要求 ${numText(minReq)} 分", color = Color(0xFFD97706), fontSize = 12.sp)
                    } else if (recorded == null) {
                        when (prediction.status) {
                            MissingPredictionStatus.required -> {
                                val req = prediction.requiredPerComponent[component.id]
                                if (req != null) {
                                    val needed = ceil(req * 100.0) / 100.0
                                    val hint = if (prediction.missingComponentIDs.size == 1) {
                                        "达到目标 ${numText(prediction.targetScore)} 分最低需考 ${"%.2f".format(needed)} 分"
                                    } else {
                                        val floorVal = ceil((prediction.floorPerComponent[component.id] ?: 0.0) * 100.0) / 100.0
                                        "均衡目标需考 ${"%.2f".format(needed)} 分（其余满分时底线 ${"%.2f".format(floorVal)} 分）"
                                    }
                                    Text(hint, color = palette.accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                }
                            }
                            MissingPredictionStatus.alreadyReached ->
                                Text("当前已达标，本项 0 分也可达目标", color = Color(0xFF16A34A), fontSize = 12.sp)
                            MissingPredictionStatus.impossible ->
                                Text("剩余项全满分仍无法达到目标", color = MaterialTheme.colorScheme.error, fontSize = 12.sp)
                            else -> Unit
                        }
                    }
                }
            }

            if (editingRules) {
                TextButton(onClick = { addComponent() }) { Text("+ 添加构成项") }
            }

            // 3. 总分与未填项预测汇总卡
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(20.dp))
                    .background(palette.elevated)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val final = scheme.finalGrade
                val normalized = scheme.normalizedFinal
                if (final != null && normalized != null) {
                    Text("总成绩 ${numText(final)} / ${numText(scheme.scale)}", color = palette.ink, fontSize = 22.sp, fontWeight = FontWeight.Black)
                    Text("折合百分制 ${numText(normalized)} · 绩点 ${"%.1f".format(gradePointOf(normalized))}", color = palette.accent, fontSize = 13.5.sp, fontWeight = FontWeight.Bold)
                } else {
                    Text("目标预测", color = palette.ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        FilterChip(
                            selected = targetPreset == GradeTargetPreset.PASS,
                            onClick = { targetPreset = GradeTargetPreset.PASS },
                            label = { Text("及格(${numText(scheme.effectivePassingScore)})") },
                        )
                        FilterChip(
                            selected = targetPreset == GradeTargetPreset.GOOD80,
                            onClick = { targetPreset = GradeTargetPreset.GOOD80 },
                            label = { Text("良好(${numText(scheme.scale * 0.8)})") },
                        )
                        FilterChip(
                            selected = targetPreset == GradeTargetPreset.EXCELLENT90,
                            onClick = { targetPreset = GradeTargetPreset.EXCELLENT90 },
                            label = { Text("优秀(${numText(scheme.scale * 0.9)})") },
                        )
                        FilterChip(
                            selected = targetPreset == GradeTargetPreset.CUSTOM,
                            onClick = { targetPreset = GradeTargetPreset.CUSTOM },
                            label = { Text("自定义") },
                        )
                    }
                    if (targetPreset == GradeTargetPreset.CUSTOM) {
                        OutlinedTextField(
                            value = customTargetText,
                            onValueChange = { customTargetText = it },
                            label = { Text("目标总分（0–${numText(scheme.scale)}）") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    val targetStr = numText(prediction.targetScore)
                    when (prediction.status) {
                        MissingPredictionStatus.required -> {
                            val names = prediction.missingComponentIDs.map { id -> scheme.components.firstOrNull { it.id == id }?.name ?: "分项" }
                            if (names.size == 1) {
                                val id = prediction.missingComponentIDs.first()
                                val req = ceil((prediction.requiredPerComponent[id] ?: 0.0) * 100.0) / 100.0
                                Text(
                                    "距离总分 $targetStr 分，还差「${names[0]}」：最低需考 ${"%.2f".format(req)} / ${numText(scheme.scale)} 分",
                                    color = palette.accent,
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Bold,
                                )
                            } else {
                                val parts = prediction.missingComponentIDs.mapNotNull { id ->
                                    val req = prediction.requiredPerComponent[id] ?: return@mapNotNull null
                                    val n = scheme.components.firstOrNull { it.id == id }?.name ?: "分项"
                                    "$n ≥ ${"%.2f".format(ceil(req * 100.0) / 100.0)}"
                                }
                                Text(
                                    "距离总分 $targetStr 分，剩余 ${names.size} 项均衡最低需考：${parts.joinToString("，")}",
                                    color = palette.accent,
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Bold,
                                )
                            }
                        }
                        MissingPredictionStatus.alreadyReached ->
                            Text("按已填成绩，剩余未填项考 0 分也能达到目标 $targetStr 分", color = Color(0xFF16A34A), fontSize = 13.5.sp, fontWeight = FontWeight.Bold)
                        MissingPredictionStatus.impossible ->
                            Text("剩余未填项即使全考满分，也无法达到目标 $targetStr 分", color = MaterialTheme.colorScheme.error, fontSize = 13.5.sp, fontWeight = FontWeight.Bold)
                        MissingPredictionStatus.invalidRule ->
                            Text("各构成项占比合计需等于 100% 才能计算总分与预测，请点「编辑规则」检查。", color = Color(0xFFD97706), fontSize = 13.sp)
                        MissingPredictionStatus.allFilled -> Unit
                    }
                }
                scheme.minimumWarnings.forEach { warning ->
                    Text("⚠ $warning", color = MaterialTheme.colorScheme.error, fontSize = 12.5.sp)
                }
            }

            Button(
                onClick = {
                    val cleanedComps = scheme.components.filter { it.name.trim().isNotEmpty() }
                    val validIds = cleanedComps.map { it.id }.toSet()
                    val cleanedScores = scheme.scores.filterKeys { it in validIds }.mapValues { it.value.coerceIn(0.0, scheme.scale) }
                    val cleanedMinimums = scheme.minimums.filterKeys { it in validIds }
                    val cleanedBranches = scheme.branches.map { b -> b.filter { it.componentID in validIds } }.filter { it.isNotEmpty() }
                    onSave(
                        scheme.copy(
                            components = cleanedComps,
                            scores = cleanedScores,
                            minimums = cleanedMinimums,
                            branches = cleanedBranches,
                        ),
                    )
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text("保存成绩与规则")
            }
        }
    }
}

private fun branchText(scheme: GradeScheme, branch: List<GradeTerm>): String {
    val parts = branch.filter { it.weight > 0.0 }
        .sortedByDescending { it.weight }
        .map { term ->
            val name = scheme.components.firstOrNull { it.id == term.componentID }?.name ?: "?"
            "${numText(term.weight * 100)}% $name"
        }
    return if (parts.isEmpty()) "未设占比" else parts.joinToString(" + ")
}

/** 默认模板：小组项目 20% / 期中测验 30% / 期末考试 50%。 */
fun defaultScheme(scale: Double = 100.0): GradeScheme {
    val project = GradeComponent(UUID.randomUUID().toString(), "项目")
    val midterm = GradeComponent(UUID.randomUUID().toString(), "期中")
    val exam = GradeComponent(UUID.randomUUID().toString(), "期末")
    return GradeScheme(
        scale = scale,
        components = listOf(project, midterm, exam),
        branches = listOf(
            listOf(
                GradeTerm(project.id, 0.20),
                GradeTerm(midterm.id, 0.30),
                GradeTerm(exam.id, 0.50),
            ),
        ),
    )
}

/** 百分制转 4.0 制绩点（与 iOS AppModel.gradePoint 一致的分段）。 */
private fun gradePointOf(percent: Double): Double = when {
    percent >= 90 -> 4.0
    percent >= 85 -> 3.7
    percent >= 82 -> 3.3
    percent >= 78 -> 3.0
    percent >= 75 -> 2.7
    percent >= 72 -> 2.3
    percent >= 68 -> 2.0
    percent >= 64 -> 1.5
    percent >= 60 -> 1.0
    else -> 0.0
}

private fun numText(value: Double): String =
    if (value % 1.0 == 0.0) value.toInt().toString() else "%.2f".format(value).trimEnd('0').trimEnd('.')
