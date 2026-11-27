package com.classday.app

import com.classday.app.core.*
import org.junit.Assert.*
import org.junit.Test

class FinalScorePredictionTest {
    private fun scheme(scale: Double = 100.0, score: Double = 80.0) = GradeScheme(scale,
        listOf(GradeComponent("work", "平时"), GradeComponent("final", "期末")),
        mapOf("work" to score), listOf(listOf(GradeTerm("work", 0.4), GradeTerm("final", 0.6))))

    @Test fun passAndTargetUseExistingScoresWithoutMutation() {
        val rule = scheme()
        assertEquals(46.6666666667, FinalScorePrediction.evaluate(rule, "final", 60.0).minimum!!, 1e-8)
        assertEquals(80.0, FinalScorePrediction.evaluate(rule, "final", 80.0).minimum!!, 1e-8)
        assertEquals(mapOf("work" to 80.0), rule.scores)
        assertEquals(46.6666666667, FinalScorePrediction.evaluate(rule.copy(scores = rule.scores + ("final" to 1.0)), "final", 60.0).minimum!!, 1e-8)
    }

    @Test fun alreadyReachedImpossibleAndExactMaximum() {
        assertEquals(PredictionStatus.alreadyReached, FinalScorePrediction.evaluate(scheme(), "final", 30.0).status)
        assertEquals(PredictionStatus.impossible, FinalScorePrediction.evaluate(scheme(), "final", 100.0).status)
        assertEquals(100.0, FinalScorePrediction.evaluate(scheme(), "final", 92.0).minimum!!, 1e-8)
        assertEquals(PredictionStatus.alreadyReached, FinalScorePrediction.evaluate(scheme(), "final", 0.0).status)
    }

    @Test fun nonHundredScaleAndBestOfAlgorithms() {
        val rule = scheme(20.0, 16.0)
        assertEquals(9.3333333333, FinalScorePrediction.evaluate(rule, "final", 60.0).minimum!!, 1e-8)
        val multi = rule.copy(branches = rule.branches + listOf(listOf(GradeTerm("final", 1.0))))
        assertEquals(9.3333333333, FinalScorePrediction.evaluate(multi, "final", 60.0).minimum!!, 1e-8)
        val constant = rule.copy(branches = rule.branches + listOf(listOf(GradeTerm("work", 1.0))))
        assertEquals(PredictionStatus.alreadyReached, FinalScorePrediction.evaluate(constant, "final", 60.0).status)
    }

    @Test fun missingOrInvalidDataNeverAssumesZero() {
        assertEquals(PredictionStatus.missingScores, FinalScorePrediction.evaluate(scheme().copy(scores = emptyMap()), "final", 60.0).status)
        for (bad in listOf(Double.NaN, Double.POSITIVE_INFINITY, -1.0, 101.0)) {
            assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme(score = bad), "final", 60.0).status)
            assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme(), "final", bad).status)
        }
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme(), "missing", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme().copy(branches = listOf(listOf(GradeTerm("final", -1.0)))), "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme().copy(branches = listOf(listOf(GradeTerm("final", 0.5)))), "final", 60.0).status)
    }

    @Test fun incompleteAlgorithmBlocksExactMinimumFromCompleteAlgorithm() {
        // 第二条算法只用期末分即可算出结果，但第一条算法缺平时成绩时不能给出精确最低分。
        val rule = scheme().copy(scores = emptyMap(), branches = listOf(
            listOf(GradeTerm("work", 0.4), GradeTerm("final", 0.6)),
            listOf(GradeTerm("final", 1.0)),
        ))
        assertEquals(PredictionStatus.missingScores, FinalScorePrediction.evaluate(rule, "final", 60.0).status)
        // 零权重分项不要求录分，也不应把规则误判为缺成绩。
        val zeroWeight = rule.copy(branches = listOf(listOf(GradeTerm("work", 0.0), GradeTerm("final", 1.0))))
        assertEquals(60.0, FinalScorePrediction.evaluate(zeroWeight, "final", 60.0).minimum!!, 1e-8)
    }

    @Test fun weightsMustBeDecimalFractionsNotPercentages() {
        // 权重按 0–1 小数录入（每条合计为 1，即 100%）；30/70 这类百分数应按无效规则拒绝。
        val decimal = scheme().copy(branches = listOf(listOf(GradeTerm("work", 0.3), GradeTerm("final", 0.7))))
        assertEquals(51.4285714286, FinalScorePrediction.evaluate(decimal, "final", 60.0).minimum!!, 1e-8)
        val percent = scheme().copy(branches = listOf(listOf(GradeTerm("work", 30.0), GradeTerm("final", 70.0))))
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(percent, "final", 60.0).status)
    }

    @Test fun structurallyInvalidRulesAreRejected() {
        val duplicate = scheme().copy(components = listOf(
            GradeComponent("work", "平时"), GradeComponent("work", "平时二"), GradeComponent("final", "期末")))
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(duplicate, "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme().copy(branches = emptyList()), "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme().copy(branches = listOf(emptyList())), "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme().copy(
            branches = listOf(listOf(GradeTerm("unknown", 1.0)))), "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme(scale = 0.0), "final", 60.0).status)
        assertEquals(PredictionStatus.invalidRule, FinalScorePrediction.evaluate(scheme(scale = Double.NaN), "final", 60.0).status)
    }

    @Test fun predictMissingSingleAndMultipleAndMinimums() {
        val proj = GradeComponent("p", "项目")
        val mid = GradeComponent("m", "期中")
        val fin = GradeComponent("f", "期末")
        val base = GradeScheme(
            scale = 100.0,
            components = listOf(proj, mid, fin),
            scores = mapOf("p" to 80.0, "m" to 70.0),
            branches = listOf(
                listOf(GradeTerm("p", 0.2), GradeTerm("m", 0.3), GradeTerm("f", 0.5)),
            ),
            minimums = mapOf("f" to 50.0),
            passingScore = 60.0,
            ruleSummary = "20% 项目 + 30% 期中 + 50% 期末",
        )

        // 缺 1 项且受限于期末最低分 50
        val single = FinalScorePrediction.predictMissing(base, 60.0)
        assertEquals(MissingPredictionStatus.required, single.status)
        assertEquals(listOf("f"), single.missingComponentIDs)
        assertEquals(50.0, single.requiredPerComponent["f"]!!, 1e-8)

        val singleHigh = FinalScorePrediction.predictMissing(base, 75.0)
        assertEquals(76.0, singleHigh.requiredPerComponent["f"]!!, 1e-8)

        // 缺 2 项均分：known = 16，需凑 44 / 0.8 = 55，大于 f 最低分 50
        val twoMissing = base.copy(scores = mapOf("p" to 80.0))
        val multi = FinalScorePrediction.predictMissing(twoMissing, 60.0)
        assertEquals(MissingPredictionStatus.required, multi.status)
        assertEquals(listOf("m", "f"), multi.missingComponentIDs)
        assertEquals(55.0, multi.requiredPerComponent["m"]!!, 1e-8)
        assertEquals(55.0, multi.requiredPerComponent["f"]!!, 1e-8)

        // 不可达
        val impossible = base.copy(scores = mapOf("p" to 0.0, "m" to 0.0))
        assertEquals(MissingPredictionStatus.impossible, FinalScorePrediction.predictMissing(impossible, 60.0).status)

        // 解析扩展 JSON 字段
        val aiJson = """{"scale": 100, "passingScore": 65, "summary": "期中30%+期末50%+项目20%", "components": ["项目", "期中", "期末"], "minimums": {"期末": 50}, "branches": [[{"component": "项目", "weight": 0.2}, {"component": "期中", "weight": 0.3}, {"component": "期末", "weight": 0.5}]]}"""
        val parsed = GradeSchemeParser.parse(aiJson)!!
        assertEquals(65.0, parsed.passingScore!!, 1e-8)
        assertEquals(65.0, parsed.effectivePassingScore, 1e-8)
        assertEquals("期中30%+期末50%+项目20%", parsed.ruleSummary)
        val finId = parsed.components.first { it.name == "期末" }.id
        assertEquals(50.0, parsed.minimums[finId]!!, 1e-8)

        // 旧 Course JSON 反序列化兼容 nameEN/nameZH
        val legacyJson = """{"id":"C1","name":"高数","teacher":"张","location":"A1","colorID":"blue","weeks":[1],"meetings":[]}"""
        val legacyCourse = ShareJson.decodeFromString<Course>(legacyJson)
        assertEquals("高数", legacyCourse.name)
        assertEquals(null, legacyCourse.nameEN)
        assertEquals(null, legacyCourse.nameZH)
    }
}
