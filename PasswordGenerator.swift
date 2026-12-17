import Foundation

enum PasswordClass: CaseIterable, Hashable {
    case lower, upper, digits, symbols
}
struct PasswordOptions {
    static let defaultSymbols = "!@#$%^&*()-_=+[]{}:,.?"
    static let ambiguous = "ilI1oO0"
    var classes = Set(PasswordClass.allCases)
    var symbols = defaultSymbols
    var exclude = true
    var excluded = ambiguous
    var length = 24
    var count = 1

    func pools() throws -> [[Character]] {
        guard (8...128).contains(length), (1...20).contains(count) else { throw PasswordError.range }
        guard !classes.isEmpty else { throw PasswordError.noClasses }
        let blocked = exclude ? Set(excluded) : []
        return try PasswordClass.allCases.filter { classes.contains($0) }.map { category in
            let source: String
            switch category {
            case .lower: source = "abcdefghijklmnopqrstuvwxyz"
            case .upper: source = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            case .digits: source = "0123456789"
            case .symbols: source = symbols.filter { char in
                guard let ascii = char.asciiValue else { return false }
                return (33...126).contains(ascii) && !char.isLetter && !char.isNumber
            }
            }
            var seen = Set<Character>()
            let pool = source.filter { !blocked.contains($0) && seen.insert($0).inserted }
            guard !pool.isEmpty else { throw PasswordError.emptyClass }
            return Array(pool)
        }
    }
}

enum PasswordError: Error {
    case range, noClasses, emptyClass, retry
}

enum PasswordGenerator {
    // The OS supplies cryptographic randomness; uniform rejection preserves the
    // distribution over all strings containing every enabled class.
    static func generate(_ options: PasswordOptions) throws -> [String] {
        let pools = try options.pools()
        let choices = pools.enumerated().flatMap { index, pool in pool.map { (index, $0) } }
        let all = (1 << pools.count) - 1
        var random = SystemRandomNumberGenerator()
        var output: [String] = []
        for _ in 0..<options.count {
            var found = false
            for _ in 0..<4096 {
                var seen = 0
                var candidate = String()
                for _ in 0..<options.length {
                    let (index, char) = choices[Int.random(in: choices.indices, using: &random)]
                    candidate.append(char)
                    seen |= 1 << index
                }
                if seen == all {
                    output.append(candidate)
                    found = true
                    break
                }
            }
            guard found else { throw PasswordError.retry }
        }
        return output
    }

    // Count valid strings by inclusion-exclusion, rather than assuming all
    // strings in the union are accepted. This measures generation, not crack time.
    static func entropy(_ options: PasswordOptions) -> Double? {
        guard let pools = try? options.pools() else { return nil }
        let total = pools.map(\.count).reduce(0, +)
        var ratio = 0.0
        for mask in 0..<(1 << pools.count) {
            let removed = pools.indices.filter { mask & (1 << $0) != 0 }.reduce(0) { $0 + pools[$1].count }
            let fraction = Double(total - removed) / Double(total)
            ratio += (mask.nonzeroBitCount.isMultiple(of: 2) ? 1 : -1) * pow(fraction, Double(options.length))
        }
        guard ratio > 0 else { return nil }
        return Double(options.length) * log2(Double(total)) + log2(ratio)
    }
}
