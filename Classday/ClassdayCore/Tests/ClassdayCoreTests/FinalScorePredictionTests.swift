import XCTest
import ClassdayCore

final class FinalScorePredictionTests: XCTestCase {
    private func scheme(scale: Double = 100, score: Double = 80) -> GradeScheme {
        GradeScheme(scale: scale, components: [GradeComponent(id: "work", name: "平时"), GradeComponent(id: "final", name: "期末")],
                    scores: ["work": score], branches: [[GradeTerm(componentID: "work", weight: 0.4), GradeTerm(componentID: "final", weight: 0.6)]])
    }

    func testPassTargetAndScale() throws {
        let rule = scheme()
        XCTAssertEqual(try XCTUnwrap(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).minimum), 46.6666666667, accuracy: 1e-8)
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 80).minimum, 80)
        XCTAssertEqual(rule.scores, ["work": 80])
        XCTAssertEqual(try XCTUnwrap(FinalScorePrediction.evaluate(scheme: scheme(scale: 20, score: 16), finalComponentID: "final", targetPercent: 60).minimum), 9.3333333333, accuracy: 1e-8)
    }

    func testStatusesAndBestOfBranches() {
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: scheme(), finalComponentID: "final", targetPercent: 30).status, .alreadyReached)
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: scheme(), finalComponentID: "final", targetPercent: 100).status, .impossible)
        var rule = scheme()
        rule.branches.append([GradeTerm(componentID: "work", weight: 1)])
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .alreadyReached)
        rule.scores = [:]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .missingScores)
    }

    func testInvalidRulesAndFinalScoreIgnored() throws {
        for bad in [Double.nan, Double.infinity, -1, 101] {
            XCTAssertEqual(FinalScorePrediction.evaluate(scheme: scheme(score: bad), finalComponentID: "final", targetPercent: 60).status, .invalidRule)
        }
        var rule = scheme()
        rule.scores["final"] = 1
        XCTAssertEqual(try XCTUnwrap(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).minimum), 46.6666666667, accuracy: 1e-8)
        rule.branches = [[GradeTerm(componentID: "final", weight: 0.5)]]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
    }

    func testIncompleteAlgorithmBlocksExactMinimum() throws {
        var rule = scheme()
        rule.scores = [:]
        // 第二条算法只用期末分即可算出结果，但第一条算法缺平时成绩时不能给出精确最低分。
        rule.branches = [[GradeTerm(componentID: "work", weight: 0.4), GradeTerm(componentID: "final", weight: 0.6)],
                         [GradeTerm(componentID: "final", weight: 1)]]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .missingScores)
        // 零权重分项不要求录分，也不应把规则误判为缺成绩。
        rule.branches = [[GradeTerm(componentID: "work", weight: 0), GradeTerm(componentID: "final", weight: 1)]]
        XCTAssertEqual(try XCTUnwrap(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).minimum), 60, accuracy: 1e-8)
    }

    func testWeightsMustBeDecimalFractionsNotPercentages() throws {
        // 权重按 0–1 小数录入（每条合计为 1，即 100%）；30/70 这类百分数应按无效规则拒绝。
        var decimal = scheme()
        decimal.branches = [[GradeTerm(componentID: "work", weight: 0.3), GradeTerm(componentID: "final", weight: 0.7)]]
        XCTAssertEqual(try XCTUnwrap(FinalScorePrediction.evaluate(scheme: decimal, finalComponentID: "final", targetPercent: 60).minimum), 51.4285714286, accuracy: 1e-8)
        var percent = scheme()
        percent.branches = [[GradeTerm(componentID: "work", weight: 30), GradeTerm(componentID: "final", weight: 70)]]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: percent, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
    }

    func testStructurallyInvalidRulesAreRejected() {
        var duplicate = scheme()
        duplicate.components.append(GradeComponent(id: "work", name: "平时二"))
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: duplicate, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
        var rule = scheme()
        rule.branches = []
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
        rule.branches = [[]]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
        rule.branches = [[GradeTerm(componentID: "unknown", weight: 1)]]
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: rule, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
        var zero = scheme()
        zero.scale = 0
        XCTAssertEqual(FinalScorePrediction.evaluate(scheme: zero, finalComponentID: "final", targetPercent: 60).status, .invalidRule)
    }

    func testPredictMissingSingleAndMultipleAndMinimums() throws {
        let proj = GradeComponent(id: "p", name: "项目")
        let mid = GradeComponent(id: "m", name: "期中")
        let fin = GradeComponent(id: "f", name: "期末")
        // 20% 项目 + 30% 期中 + 50% 期末
        let base = GradeScheme(
            scale: 100,
            components: [proj, mid, fin],
            scores: ["p": 80, "m": 70],
            branches: [[
                GradeTerm(componentID: "p", weight: 0.2),
                GradeTerm(componentID: "m", weight: 0.3),
                GradeTerm(componentID: "f", weight: 0.5)
            ]],
            minimums: ["f": 50],
            passingScore: 60,
            ruleSummary: "20% 项目 + 30% 期中 + 50% 期末"
        )

        // 1. 缺 1 项（期末）：known = 16 + 21 = 37，目标 60 -> (60 - 37) / 0.5 = 46，但期末最低分要求 50 -> 取 50
        let single = FinalScorePrediction.predictMissing(scheme: base, targetScore: 60)
        XCTAssertEqual(single.status, .required)
        XCTAssertEqual(single.missingComponentIDs, ["f"])
        XCTAssertEqual(try XCTUnwrap(single.requiredPerComponent["f"]), 50.0, accuracy: 1e-8)

        // 目标 75 -> (75 - 37) / 0.5 = 76
        let singleHigh = FinalScorePrediction.predictMissing(scheme: base, targetScore: 75)
        XCTAssertEqual(singleHigh.status, .required)
        XCTAssertEqual(try XCTUnwrap(singleHigh.requiredPerComponent["f"]), 76.0, accuracy: 1e-8)

        // 2. 缺多项（期中与期末）：known = 16，总目标 60 -> 0.3m + 0.5f = 44，f 下限 50 -> m = (44 - 25)/0.3 = 63.3333...
        var twoMissing = base
        twoMissing.scores = ["p": 80]
        let multi = FinalScorePrediction.predictMissing(scheme: twoMissing, targetScore: 60)
        XCTAssertEqual(multi.status, .required)
        XCTAssertEqual(multi.missingComponentIDs, ["m", "f"])
        XCTAssertEqual(try XCTUnwrap(multi.requiredPerComponent["f"]), 50.0, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(multi.requiredPerComponent["m"]), 55.0, accuracy: 1e-8)

        // 3. 已填全
        var allFilled = base
        allFilled.scores["f"] = 80
        XCTAssertEqual(FinalScorePrediction.predictMissing(scheme: allFilled, targetScore: 60).status, .allFilled)

        // 4. 不可达
        var impossible = base
        impossible.scores = ["p": 0, "m": 0]
        XCTAssertEqual(FinalScorePrediction.predictMissing(scheme: impossible, targetScore: 60).status, .impossible)

        // 5. 解析新字段 passingScore / minimums / summary
        let aiJSON = #"{"scale": 100, "passingScore": 65, "summary": "期中30%+期末50%+项目20%", "components": ["项目", "期中", "期末"], "minimums": {"期末": 50}, "branches": [[{"component": "项目", "weight": 0.2}, {"component": "期中", "weight": 0.3}, {"component": "期末", "weight": 0.5}]]}"#
        let parsed = try XCTUnwrap(GradeSchemeParser.parse(aiJSON))
        XCTAssertEqual(parsed.passingScore, 65)
        XCTAssertEqual(parsed.effectivePassingScore, 65)
        XCTAssertEqual(parsed.ruleSummary, "期中30%+期末50%+项目20%")
        let finID = try XCTUnwrap(parsed.components.first { $0.name == "期末" }?.id)
        XCTAssertEqual(parsed.minimums[finID], 50)
    }
}
