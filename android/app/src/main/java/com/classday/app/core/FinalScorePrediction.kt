package com.classday.app.core

enum class PredictionStatus { required, alreadyReached, impossible, missingScores, invalidRule }
data class FinalScoreResult(val status: PredictionStatus, val minimum: Double? = null)

/** Read-only what-if calculation. The selected final component's recorded score is ignored. */
object FinalScorePrediction {
    fun evaluate(scheme: GradeScheme, finalComponentID: String, targetPercent: Double): FinalScoreResult {
        fun invalid() = FinalScoreResult(PredictionStatus.invalidRule)
        val ids = scheme.components.map { it.id }.toSet()
        if (!scheme.scale.isFinite() || scheme.scale <= 0 || !targetPercent.isFinite() ||
            targetPercent !in 0.0..100.0 || finalComponentID !in ids || ids.size != scheme.components.size ||
            scheme.branches.isEmpty()) return invalid()
        val target = targetPercent / 100 * scheme.scale
        var best = Double.POSITIVE_INFINITY
        var missing = false
        for (branch in scheme.branches) {
            if (branch.isEmpty() || branch.any { !it.weight.isFinite() || it.weight < 0 || it.componentID !in ids } ||
                kotlin.math.abs(branch.sumOf { it.weight } - 1) > 1e-6) return invalid()
            var known = 0.0
            var finalWeight = 0.0
            for (term in branch) {
                if (term.weight == 0.0) continue
                if (term.componentID == finalComponentID) { finalWeight += term.weight; continue }
                val score = scheme.scores[term.componentID]
                if (score == null) { missing = true; continue }
                if (!score.isFinite() || score < 0 || score > scheme.scale) return invalid()
                known += term.weight * score
            }
            if (!known.isFinite()) return invalid()
            val needed = when {
                known >= target -> 0.0
                finalWeight > 0 -> (target - known) / finalWeight
                else -> Double.POSITIVE_INFINITY
            }
            best = minOf(best, needed)
        }
        // Do not present an exact minimum while another algorithm has unrecorded inputs.
        if (missing) return FinalScoreResult(PredictionStatus.missingScores)
        if (best <= 0) return FinalScoreResult(PredictionStatus.alreadyReached, 0.0)
        if (best > scheme.scale + scheme.scale * 1e-10) return FinalScoreResult(PredictionStatus.impossible)
        return FinalScoreResult(PredictionStatus.required, best.coerceAtMost(scheme.scale))
    }

    /**
     * 通用未填项最低分预测：自动识别所有未填分项，
     * 结合单项最低分要求与多条取高规则，算出总分达到 targetScore 所需的最低分数。
     */
    fun predictMissing(scheme: GradeScheme, targetScore: Double): MissingScorePrediction {
        fun invalid() = MissingScorePrediction(
            status = MissingPredictionStatus.invalidRule,
            targetScore = targetScore,
            missingComponentIDs = emptyList(),
            requiredPerComponent = emptyMap(),
            floorPerComponent = emptyMap(),
            bestBranchIndex = null,
            minimumViolations = emptyList(),
        )

        val ids = scheme.components.map { it.id }.toSet()
        if (!scheme.scale.isFinite() || scheme.scale <= 0.0 ||
            !targetScore.isFinite() || targetScore < 0.0 || targetScore > scheme.scale ||
            scheme.components.isEmpty() || ids.size != scheme.components.size ||
            scheme.branches.isEmpty()
        ) return invalid()

        for (branch in scheme.branches) {
            if (branch.isEmpty() ||
                branch.any { !it.weight.isFinite() || it.weight < 0.0 || it.componentID !in ids } ||
                kotlin.math.abs(branch.sumOf { it.weight } - 1.0) > 1e-4
            ) return invalid()
        }
        for ((id, score) in scheme.scores) {
            if (id in ids && (!score.isFinite() || score < 0.0 || score > scheme.scale)) return invalid()
        }
        for ((id, minReq) in scheme.minimums) {
            if (id in ids && (!minReq.isFinite() || minReq < 0.0)) return invalid()
        }

        val orderIndex = scheme.components.withIndex().associate { it.value.id to it.index }
        val allViolations = scheme.components.mapNotNull { comp ->
            val minReq = scheme.minimums[comp.id] ?: return@mapNotNull null
            val score = scheme.scores[comp.id] ?: return@mapNotNull null
            if (score + 1e-9 < minReq) "${comp.name} 当前低于最低要求（需至少 ${formatScore(minReq)} 分）" else null
        }

        val activeIDs = scheme.branches.flatten().filter { it.weight > 0.0 }.map { it.componentID }.toSet()
        if (activeIDs.isNotEmpty() && activeIDs.all { scheme.scores.containsKey(it) }) {
            return MissingScorePrediction(
                status = MissingPredictionStatus.allFilled,
                targetScore = targetScore,
                missingComponentIDs = emptyList(),
                requiredPerComponent = emptyMap(),
                floorPerComponent = emptyMap(),
                bestBranchIndex = scheme.bestBranchIndex,
                minimumViolations = allViolations,
            )
        }

        data class BranchCandidate(
            val index: Int,
            val status: MissingPredictionStatus,
            val missingIDs: List<String>,
            val required: Map<String, Double>,
            val floor: Map<String, Double>,
            val maxRequired: Double,
        )

        val candidates = mutableListOf<BranchCandidate>()

        scheme.branches.forEachIndexed { branchIndex, branch ->
            val mergedWeights = linkedMapOf<String, Double>()
            for (term in branch) {
                if (term.weight > 0.0) {
                    mergedWeights[term.componentID] = (mergedWeights[term.componentID] ?: 0.0) + term.weight
                }
            }

            // 已填项若低于该方案要求的单项最低分，此方案直接失效
            val violated = mergedWeights.keys.any { compId ->
                val score = scheme.scores[compId] ?: return@any false
                val minReq = scheme.minimums[compId] ?: return@any false
                score + 1e-9 < minReq
            }
            if (violated) return@forEachIndexed

            var known = 0.0
            val missingList = mutableListOf<String>()
            for ((compId, weight) in mergedWeights) {
                val score = scheme.scores[compId]
                if (score != null) known += weight * score else missingList += compId
            }
            val missingIDs = missingList.sortedBy { orderIndex[it] ?: 0 }

            if (missingIDs.isEmpty()) {
                if (known + 1e-9 >= targetScore) {
                    candidates += BranchCandidate(
                        index = branchIndex,
                        status = MissingPredictionStatus.alreadyReached,
                        missingIDs = emptyList(),
                        required = emptyMap(),
                        floor = emptyMap(),
                        maxRequired = 0.0,
                    )
                }
                return@forEachIndexed
            }

            val lowerBounds = mutableMapOf<String, Double>()
            for (id in missingIDs) {
                val minReq = maxOf(0.0, scheme.minimums[id] ?: 0.0)
                if (minReq > scheme.scale + 1e-9) return@forEachIndexed
                lowerBounds[id] = minReq
            }

            val maxMissingContrib = missingIDs.sumOf { (mergedWeights[it] ?: 0.0) * scheme.scale }
            if (known + maxMissingContrib + 1e-9 < targetScore) return@forEachIndexed

            val minMissingContrib = missingIDs.sumOf { (mergedWeights[it] ?: 0.0) * (lowerBounds[it] ?: 0.0) }
            val required = mutableMapOf<String, Double>()

            if (known + minMissingContrib + 1e-9 >= targetScore) {
                for (id in missingIDs) {
                    required[id] = minOf(scheme.scale, lowerBounds[id] ?: 0.0)
                }
                val allZero = required.values.all { it <= 1e-9 }
                candidates += BranchCandidate(
                    index = branchIndex,
                    status = if (allZero) MissingPredictionStatus.alreadyReached else MissingPredictionStatus.required,
                    missingIDs = missingIDs,
                    required = required,
                    floor = required,
                    maxRequired = required.values.maxOrNull() ?: 0.0,
                )
                return@forEachIndexed
            }

            val free = missingIDs.toMutableSet()
            var fixedContrib = 0.0
            while (free.isNotEmpty()) {
                val freeWeight = free.sumOf { mergedWeights[it] ?: 0.0 }
                if (freeWeight <= 1e-12) break
                val avg = (targetScore - known - fixedContrib) / freeWeight
                val newlyFixed = mutableListOf<String>()
                for (id in free) {
                    val lb = lowerBounds[id] ?: 0.0
                    if (lb + 1e-9 >= avg) {
                        val clamped = minOf(scheme.scale, lb)
                        required[id] = clamped
                        fixedContrib += (mergedWeights[id] ?: 0.0) * clamped
                        newlyFixed += id
                    }
                }
                if (newlyFixed.isEmpty()) {
                    val clampedAvg = minOf(scheme.scale, maxOf(0.0, avg))
                    for (id in free) required[id] = clampedAvg
                    break
                } else {
                    free.removeAll(newlyFixed.toSet())
                }
            }

            for (id in missingIDs) {
                if (!required.containsKey(id)) {
                    required[id] = minOf(scheme.scale, lowerBounds[id] ?: 0.0)
                }
            }

            val floorMap = mutableMapOf<String, Double>()
            for (id in missingIDs) {
                val w = mergedWeights[id] ?: 0.0
                val otherMax = missingIDs.filter { it != id }.sumOf { (mergedWeights[it] ?: 0.0) * scheme.scale }
                val rawFloor = if (w > 1e-12) (targetScore - known - otherMax) / w else 0.0
                val clamped = minOf(scheme.scale, maxOf(lowerBounds[id] ?: 0.0, maxOf(0.0, rawFloor)))
                floorMap[id] = clamped
            }

            candidates += BranchCandidate(
                index = branchIndex,
                status = MissingPredictionStatus.required,
                missingIDs = missingIDs,
                required = required,
                floor = floorMap,
                maxRequired = required.values.maxOrNull() ?: 0.0,
            )
        }

        candidates.firstOrNull { it.status == MissingPredictionStatus.alreadyReached }?.let { reached ->
            return MissingScorePrediction(
                status = MissingPredictionStatus.alreadyReached,
                targetScore = targetScore,
                missingComponentIDs = reached.missingIDs,
                requiredPerComponent = reached.required,
                floorPerComponent = reached.floor,
                bestBranchIndex = reached.index,
                minimumViolations = allViolations,
            )
        }

        candidates.minByOrNull { it.maxRequired }?.let { best ->
            return MissingScorePrediction(
                status = MissingPredictionStatus.required,
                targetScore = targetScore,
                missingComponentIDs = best.missingIDs,
                requiredPerComponent = best.required,
                floorPerComponent = best.floor,
                bestBranchIndex = best.index,
                minimumViolations = allViolations,
            )
        }

        val fallbackMissing = scheme.components.map { it.id }.filter { it in activeIDs && !scheme.scores.containsKey(it) }
        return MissingScorePrediction(
            status = MissingPredictionStatus.impossible,
            targetScore = targetScore,
            missingComponentIDs = fallbackMissing,
            requiredPerComponent = emptyMap(),
            floorPerComponent = emptyMap(),
            bestBranchIndex = null,
            minimumViolations = allViolations,
        )
    }

    private fun formatScore(value: Double): String =
        if (value % 1.0 == 0.0) value.toInt().toString() else "%.2f".format(value).trimEnd('0').trimEnd('.')
}

enum class MissingPredictionStatus { allFilled, alreadyReached, required, impossible, invalidRule }

data class MissingScorePrediction(
    val status: MissingPredictionStatus,
    val targetScore: Double,
    val missingComponentIDs: List<String>,
    val requiredPerComponent: Map<String, Double>,
    val floorPerComponent: Map<String, Double>,
    val bestBranchIndex: Int?,
    val minimumViolations: List<String>,
)
