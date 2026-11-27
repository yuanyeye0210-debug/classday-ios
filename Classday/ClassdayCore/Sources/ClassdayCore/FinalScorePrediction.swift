import Foundation

public enum PredictionStatus: String, Equatable, Sendable {
    case required, alreadyReached, impossible, missingScores, invalidRule
}

public struct FinalScoreResult: Equatable, Sendable {
    public var status: PredictionStatus
    public var minimum: Double?
    public init(status: PredictionStatus, minimum: Double? = nil) {
        self.status = status
        self.minimum = minimum
    }
}

/// Read-only what-if calculation; never changes scores or assumes missing scores are zero.
public enum FinalScorePrediction {
    public static func evaluate(scheme: GradeScheme, finalComponentID: String, targetPercent: Double) -> FinalScoreResult {
        let invalid = FinalScoreResult(status: .invalidRule)
        let ids = Set(scheme.components.map(\.id))
        guard scheme.scale.isFinite, scheme.scale > 0, targetPercent.isFinite,
              (0...100).contains(targetPercent), ids.contains(finalComponentID),
              ids.count == scheme.components.count, !scheme.branches.isEmpty else { return invalid }
        let target = targetPercent / 100 * scheme.scale
        var best = Double.infinity
        var missing = false
        for branch in scheme.branches {
            guard !branch.isEmpty,
                  branch.allSatisfy({ $0.weight.isFinite && $0.weight >= 0 && ids.contains($0.componentID) }),
                  abs(branch.reduce(0) { $0 + $1.weight } - 1) <= 1e-6 else { return invalid }
            var known = 0.0
            var finalWeight = 0.0
            for term in branch {
                if term.weight == 0 { continue }
                if term.componentID == finalComponentID { finalWeight += term.weight; continue }
                guard let score = scheme.scores[term.componentID] else { missing = true; continue }
                guard score.isFinite, score >= 0, score <= scheme.scale else { return invalid }
                known += term.weight * score
            }
            guard known.isFinite else { return invalid }
            let needed: Double
            if known >= target { needed = 0 }
            else if finalWeight > 0 { needed = (target - known) / finalWeight }
            else { needed = .infinity }
            best = min(best, needed)
        }
        if missing { return FinalScoreResult(status: .missingScores) }
        if best <= 0 { return FinalScoreResult(status: .alreadyReached, minimum: 0) }
        if best > scheme.scale + scheme.scale * 1e-10 { return FinalScoreResult(status: .impossible) }
        return FinalScoreResult(status: .required, minimum: min(best, scheme.scale))
    }

    /// 通用未填项最低分预测：自动识别当前规则里所有未填成绩的分项，
    /// 结合每项最低分要求与多条取高规则，算出使总成绩达到 `targetScore` 的最低需考分。
    public static func predictMissing(scheme: GradeScheme, targetScore: Double) -> MissingScorePrediction {
        let invalid = MissingScorePrediction(
            status: .invalidRule,
            targetScore: targetScore,
            missingComponentIDs: [],
            requiredPerComponent: [:],
            floorPerComponent: [:],
            bestBranchIndex: nil,
            minimumViolations: []
        )
        let ids = Set(scheme.components.map(\.id))
        guard scheme.scale.isFinite, scheme.scale > 0,
              targetScore.isFinite, targetScore >= 0, targetScore <= scheme.scale,
              !scheme.components.isEmpty,
              ids.count == scheme.components.count,
              !scheme.branches.isEmpty else {
            return invalid
        }
        for branch in scheme.branches {
            guard !branch.isEmpty,
                  branch.allSatisfy({ $0.weight.isFinite && $0.weight >= 0 && ids.contains($0.componentID) }),
                  abs(branch.reduce(0) { $0 + $1.weight } - 1) <= 1e-4 else {
                return invalid
            }
        }
        for (id, score) in scheme.scores where ids.contains(id) {
            guard score.isFinite, score >= 0, score <= scheme.scale else { return invalid }
        }
        for (id, minReq) in scheme.minimums where ids.contains(id) {
            guard minReq.isFinite, minReq >= 0 else { return invalid }
        }

        let nameByID = Dictionary(uniqueKeysWithValues: scheme.components.map { ($0.id, $0.name) })
        let orderIndex = Dictionary(uniqueKeysWithValues: scheme.components.enumerated().map { ($1.id, $0) })

        let allViolations: [String] = scheme.components.compactMap { comp in
            guard let minReq = scheme.minimums[comp.id],
                  let score = scheme.scores[comp.id],
                  score + 1e-9 < minReq else { return nil }
            return "\(comp.name) 当前低于最低要求（需至少 \(formatScore(minReq)) 分）"
        }

        // 所有含有效权重且有参与的分项都已录分 -> 返回 allFilled
        let activeIDs = Set(scheme.branches.flatMap { $0.filter { $0.weight > 0 }.map(\.componentID) })
        if !activeIDs.isEmpty && activeIDs.allSatisfy({ scheme.scores[$0] != nil }) {
            return MissingScorePrediction(
                status: .allFilled,
                targetScore: targetScore,
                missingComponentIDs: [],
                requiredPerComponent: [:],
                floorPerComponent: [:],
                bestBranchIndex: scheme.bestBranchIndex,
                minimumViolations: allViolations
            )
        }

        struct BranchCandidate {
            var index: Int
            var status: MissingPredictionStatus
            var missingIDs: [String]
            var required: [String: Double]
            var floor: [String: Double]
            var maxRequired: Double
        }

        var candidates: [BranchCandidate] = []

        for (branchIndex, branch) in scheme.branches.enumerated() {
            // 按 componentID 合并同方案内的重复引用项
            var mergedWeights: [String: Double] = [:]
            for term in branch where term.weight > 0 {
                mergedWeights[term.componentID, default: 0] += term.weight
            }

            // 如果该方案有已录分的分项低于其单项最低分，则该方案直接不合格，跳过
            var branchViolated = false
            for (compID, _) in mergedWeights {
                if let score = scheme.scores[compID],
                   let minReq = scheme.minimums[compID],
                   score + 1e-9 < minReq {
                    branchViolated = true
                    break
                }
            }
            if branchViolated { continue }

            var known = 0.0
            var missingIDs: [String] = []
            for (compID, weight) in mergedWeights {
                if let score = scheme.scores[compID] {
                    known += weight * score
                } else {
                    missingIDs.append(compID)
                }
            }
            missingIDs.sort { (orderIndex[$0] ?? 0) < (orderIndex[$1] ?? 0) }

            if missingIDs.isEmpty {
                if known + 1e-9 >= targetScore {
                    candidates.append(BranchCandidate(
                        index: branchIndex,
                        status: .alreadyReached,
                        missingIDs: [],
                        required: [:],
                        floor: [:],
                        maxRequired: 0
                    ))
                }
                continue
            }

            // 检查每个未填项单项最低分是否本身超过满分
            var impossibleMin = false
            var lowerBounds: [String: Double] = [:]
            for id in missingIDs {
                let minReq = max(0.0, scheme.minimums[id] ?? 0.0)
                if minReq > scheme.scale + 1e-9 {
                    impossibleMin = true
                    break
                }
                lowerBounds[id] = minReq
            }
            if impossibleMin { continue }

            let maxMissingContrib = missingIDs.reduce(0.0) { $0 + (mergedWeights[$1] ?? 0) * scheme.scale }
            if known + maxMissingContrib + 1e-9 < targetScore {
                continue
            }

            let minMissingContrib = missingIDs.reduce(0.0) { $0 + (mergedWeights[$1] ?? 0) * (lowerBounds[$1] ?? 0) }
            var required: [String: Double] = [:]

            if known + minMissingContrib + 1e-9 >= targetScore {
                for id in missingIDs {
                    required[id] = min(scheme.scale, lowerBounds[id] ?? 0)
                }
                let allZero = required.values.allSatisfy { $0 <= 1e-9 }
                candidates.append(BranchCandidate(
                    index: branchIndex,
                    status: allZero ? .alreadyReached : .required,
                    missingIDs: missingIDs,
                    required: required,
                    floor: required,
                    maxRequired: required.values.max() ?? 0
                ))
                continue
            }

            // 迭代水填充求未填项满足总分与各自最低分的最小均衡解
            var free = Set(missingIDs)
            var fixedContrib = 0.0
            while !free.isEmpty {
                let freeWeight = free.reduce(0.0) { $0 + (mergedWeights[$1] ?? 0) }
                guard freeWeight > 1e-12 else { break }
                let avg = (targetScore - known - fixedContrib) / freeWeight
                var newlyFixed: [String] = []
                for id in free {
                    let lb = lowerBounds[id] ?? 0
                    if lb + 1e-9 >= avg {
                        required[id] = min(scheme.scale, lb)
                        fixedContrib += (mergedWeights[id] ?? 0) * (required[id] ?? 0)
                        newlyFixed.append(id)
                    }
                }
                if newlyFixed.isEmpty {
                    let clampedAvg = min(scheme.scale, max(0.0, avg))
                    for id in free {
                        required[id] = clampedAvg
                    }
                    break
                } else {
                    for id in newlyFixed { free.remove(id) }
                }
            }

            // 若上面因为浮点或极端下限导致仍存在未赋值项，补齐
            for id in missingIDs where required[id] == nil {
                required[id] = min(scheme.scale, lowerBounds[id] ?? 0)
            }

            // 计算每项在其余未填项均满分时的绝对底线分
            var floorMap: [String: Double] = [:]
            for id in missingIDs {
                let w = mergedWeights[id] ?? 0
                let otherMax = missingIDs.filter { $0 != id }.reduce(0.0) { $0 + (mergedWeights[$1] ?? 0) * scheme.scale }
                let rawFloor = w > 1e-12 ? (targetScore - known - otherMax) / w : 0
                let clamped = min(scheme.scale, max(lowerBounds[id] ?? 0, max(0.0, rawFloor)))
                floorMap[id] = clamped
            }

            candidates.append(BranchCandidate(
                index: branchIndex,
                status: .required,
                missingIDs: missingIDs,
                required: required,
                floor: floorMap,
                maxRequired: required.values.max() ?? 0
            ))
        }

        if let reached = candidates.first(where: { $0.status == .alreadyReached }) {
            return MissingScorePrediction(
                status: .alreadyReached,
                targetScore: targetScore,
                missingComponentIDs: reached.missingIDs,
                requiredPerComponent: reached.required,
                floorPerComponent: reached.floor,
                bestBranchIndex: reached.index,
                minimumViolations: allViolations
            )
        }

        if let best = candidates.min(by: { $0.maxRequired < $1.maxRequired }) {
            return MissingScorePrediction(
                status: .required,
                targetScore: targetScore,
                missingComponentIDs: best.missingIDs,
                requiredPerComponent: best.required,
                floorPerComponent: best.floor,
                bestBranchIndex: best.index,
                minimumViolations: allViolations
            )
        }

        // 不可达时尽量返回第一条方案里未填的项列表，便于界面展示提示
        let fallbackMissing = scheme.components
            .map(\.id)
            .filter { activeIDs.contains($0) && scheme.scores[$0] == nil }
        _ = nameByID
        return MissingScorePrediction(
            status: .impossible,
            targetScore: targetScore,
            missingComponentIDs: fallbackMissing,
            requiredPerComponent: [:],
            floorPerComponent: [:],
            bestBranchIndex: nil,
            minimumViolations: allViolations
        )
    }

    private static func formatScore(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
    }
}

public enum MissingPredictionStatus: String, Equatable, Sendable {
    case allFilled
    case alreadyReached
    case required
    case impossible
    case invalidRule
}

public struct MissingScorePrediction: Equatable, Sendable {
    public var status: MissingPredictionStatus
    public var targetScore: Double
    public var missingComponentIDs: [String]
    public var requiredPerComponent: [String: Double]
    public var floorPerComponent: [String: Double]
    public var bestBranchIndex: Int?
    public var minimumViolations: [String]

    public init(
        status: MissingPredictionStatus,
        targetScore: Double,
        missingComponentIDs: [String],
        requiredPerComponent: [String: Double],
        floorPerComponent: [String: Double],
        bestBranchIndex: Int?,
        minimumViolations: [String]
    ) {
        self.status = status
        self.targetScore = targetScore
        self.missingComponentIDs = missingComponentIDs
        self.requiredPerComponent = requiredPerComponent
        self.floorPerComponent = floorPerComponent
        self.bestBranchIndex = bestBranchIndex
        self.minimumViolations = minimumViolations
    }
}
