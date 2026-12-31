import ActivityKit

struct ReviewAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let completed: Int
    }

    let total: Int
}
