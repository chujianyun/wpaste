import Foundation

/// Aggregates one or more file-cleanup failures after all other cleanup steps
/// have still been attempted.
struct CleanupError: LocalizedError, Equatable {
    let failedCount: Int
    let failureDescriptions: [String]

    init(failedCount: Int, firstError: Error) {
        self.failedCount = max(1, failedCount)
        self.failureDescriptions = [firstError.localizedDescription]
    }

    init(errors: [Error]) {
        self.failedCount = errors.count
        self.failureDescriptions = errors.map(\.localizedDescription)
    }

    var errorDescription: String? {
        let detail = failureDescriptions.first ?? "未知错误"
        if failedCount <= 1 { return detail }
        return "\(failedCount) 项清理失败（\(detail)）"
    }
}
