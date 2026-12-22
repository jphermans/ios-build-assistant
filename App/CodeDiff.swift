import Foundation

enum CodeDiffKind: Equatable {
    case context, added, removed
}

struct CodeDiffLine: Identifiable, Equatable {
    let id: Int
    let kind: CodeDiffKind
    let oldLine: Int?
    let newLine: Int?
    let text: String
}

struct CodeDiffFile: Identifiable, Equatable {
    let path: String
    let oldText: String
    let newText: String
    let added: Int
    let removed: Int
    let isNewFile: Bool
    var id: String { path }
}

/// Lightweight line-by-line diff (LCS) for AI edits; no external dependency.
enum CodeDiffEngine {
    static func diff(path: String, oldText: String, newText: String, isNewFile: Bool = false) -> CodeDiffFile? {
        if oldText == newText { return nil }
        let oldLines = oldText.isEmpty ? [] : oldText.components(separatedBy: "\n")
        let newLines = newText.isEmpty ? [] : newText.components(separatedBy: "\n")
        var added = 0
        var removed = 0
        // For very large files fall back to a block replacement summary to keep
        // the UI responsive; typical Swift sources use the full LCS path.
        if oldLines.count > 1_200 || newLines.count > 1_200 {
            let oldSet = oldLines
            let newSet = newLines
            // Count diff naively by common prefix/suffix.
            var prefix = 0
            while prefix < oldSet.count && prefix < newSet.count && oldSet[prefix] == newSet[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < oldSet.count - prefix && suffix < newSet.count - prefix && oldSet[oldSet.count - 1 - suffix] == newSet[newSet.count - 1 - suffix] { suffix += 1 }
            removed = max(0, oldSet.count - prefix - suffix)
            added = max(0, newSet.count - prefix - suffix)
            return CodeDiffFile(path: path, oldText: oldText, newText: newText, added: added, removed: removed, isNewFile: isNewFile)
        }
        let n = oldLines.count
        let m = newLines.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    dp[i][j] = oldLines[i] == newLines[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n && j < m && oldLines[i] == newLines[j] { i += 1; j += 1 }
            else if j < m && (i == n || dp[i][j + 1] >= dp[i + 1][j]) { added += 1; j += 1 }
            else if i < n { removed += 1; i += 1 }
            else { break }
        }
        if added == 0 && removed == 0 { return nil }
        return CodeDiffFile(path: path, oldText: oldText, newText: newText, added: added, removed: removed, isNewFile: isNewFile)
    }

    /// Unified-style line rows for the selected file with line numbers.
    static func lines(for diff: CodeDiffFile) -> [CodeDiffLine] {
        let oldLines = diff.oldText.isEmpty ? [] : diff.oldText.components(separatedBy: "\n")
        let newLines = diff.newText.isEmpty ? [] : diff.newText.components(separatedBy: "\n")
        if oldLines.count > 1_200 || newLines.count > 1_200 {
            var rows: [CodeDiffLine] = []
            var id = 0
            for (index, line) in oldLines.enumerated() where !(diff.oldText.isEmpty && oldLines.count == 1) {
                rows.append(CodeDiffLine(id: id, kind: .removed, oldLine: index + 1, newLine: nil, text: line)); id += 1
            }
            for (index, line) in newLines.enumerated() {
                rows.append(CodeDiffLine(id: id, kind: .added, oldLine: nil, newLine: index + 1, text: line)); id += 1
            }
            return rows
        }
        let n = oldLines.count, m = newLines.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    dp[i][j] = oldLines[i] == newLines[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        // Build edit operations first.
        enum Op { case equal(String), remove(String), add(String) }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n && j < m && oldLines[i] == newLines[j] { ops.append(.equal(oldLines[i])); i += 1; j += 1 }
            else if j < m && (i == n || dp[i][j + 1] >= dp[i + 1][j]) { ops.append(.add(newLines[j])); j += 1 }
            else if i < n { ops.append(.remove(oldLines[i])); i += 1 }
            else if j < m { ops.append(.add(newLines[j])); j += 1 }
        }
        // Limit context to 3 lines around changes.
        let changedIndices = ops.enumerated().filter { if case .equal = $0.element { return false }; return true }.map(\.offset)
        var visible = Set<Int>()
        for idx in changedIndices {
            for k in max(0, idx - 3)...min(ops.count - 1, idx + 3) { visible.insert(k) }
        }
        var rows: [CodeDiffLine] = []
        var id = 0
        var oldNo = 1, newNo = 1
        var lastVisible = -10
        for (idx, op) in ops.enumerated() {
            let isVisible = visible.contains(idx)
            switch op {
            case .equal(let line):
                if isVisible { rows.append(CodeDiffLine(id: id, kind: .context, oldLine: oldNo, newLine: newNo, text: line)); id += 1; lastVisible = idx }
                oldNo += 1; newNo += 1
            case .remove(let line):
                if isVisible {
                    if idx - lastVisible > 1 { rows.append(CodeDiffLine(id: id, kind: .context, oldLine: nil, newLine: nil, text: "⋯")); id += 1 }
                    rows.append(CodeDiffLine(id: id, kind: .removed, oldLine: oldNo, newLine: nil, text: line)); id += 1; lastVisible = idx
                }
                oldNo += 1
            case .add(let line):
                if isVisible {
                    if idx - lastVisible > 1 { rows.append(CodeDiffLine(id: id, kind: .context, oldLine: nil, newLine: nil, text: "⋯")); id += 1 }
                    rows.append(CodeDiffLine(id: id, kind: .added, oldLine: nil, newLine: newNo, text: line)); id += 1; lastVisible = idx
                }
                newNo += 1
            }
        }
        return rows
    }
}
