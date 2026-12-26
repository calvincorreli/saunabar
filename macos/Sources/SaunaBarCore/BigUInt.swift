import Foundation

/// Minimal, dependency-free arbitrary-precision unsigned integer (base 2^32)
/// built for 3072-bit SRP-6a modular arithmetic.
public struct BigUInt: Equatable, Comparable, Hashable, Sendable {
    /// Little-endian 32-bit limbs (least significant limb at index 0).
    /// Normalized so there are no trailing zero limbs (zero is `[]`).
    private var limbs: [UInt32]

    public static let zero = BigUInt(limbs: [])
    public static let one = BigUInt(limbs: [1])

    private init(limbs: [UInt32]) {
        var trimmed = limbs
        while trimmed.last == 0 {
            trimmed.removeLast()
        }
        self.limbs = trimmed
    }

    public init(_ value: UInt64) {
        if value == 0 {
            self.limbs = []
        } else if value <= UInt64(UInt32.max) {
            self.limbs = [UInt32(value)]
        } else {
            self.limbs = [UInt32(value & 0xFFFF_FFFF), UInt32(value >> 32)]
        }
    }

    public init?(hex: String) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("0x") || clean.hasPrefix("0X") {
            clean.removeFirst(2)
        }
        guard !clean.isEmpty else { return nil }
        if clean.count % 2 == 1 {
            clean = "0" + clean
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else {
                return nil
            }
            bytes.append(byte)
            idx = next
        }
        self.init(bigEndianBytes: bytes)
    }

    public init(bigEndianBytes bytes: [UInt8]) {
        var firstNonZero = 0
        while firstNonZero < bytes.count && bytes[firstNonZero] == 0 {
            firstNonZero += 1
        }
        let slice = bytes[firstNonZero...]
        guard !slice.isEmpty else {
            self.init(limbs: [])
            return
        }
        var result: [UInt32] = []
        result.reserveCapacity((slice.count + 3) / 4)
        var i = slice.endIndex
        while i > slice.startIndex {
            var limb: UInt32 = 0
            var shift: UInt32 = 0
            for _ in 0..<4 {
                guard i > slice.startIndex else { break }
                i = slice.index(before: i)
                limb |= UInt32(slice[i]) << shift
                shift += 8
            }
            result.append(limb)
        }
        self.init(limbs: result)
    }

    public var isZero: Bool { limbs.isEmpty }

    public var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    public func bit(at index: Int) -> Bool {
        let limbIndex = index / 32
        guard limbIndex < limbs.count else { return false }
        return ((limbs[limbIndex] >> (index % 32)) & 1) != 0
    }

    public var hexString: String {
        guard !limbs.isEmpty else { return "0" }
        var out = String(limbs[limbs.count - 1], radix: 16)
        for i in stride(from: limbs.count - 2, through: 0, by: -1) {
            let part = String(limbs[i], radix: 16)
            if part.count < 8 {
                out.append(String(repeating: "0", count: 8 - part.count))
            }
            out.append(part)
        }
        return out
    }

    public static func < (lhs: BigUInt, rhs: BigUInt) -> Bool {
        if lhs.limbs.count != rhs.limbs.count {
            return lhs.limbs.count < rhs.limbs.count
        }
        for i in stride(from: lhs.limbs.count - 1, through: 0, by: -1) {
            if lhs.limbs[i] != rhs.limbs[i] {
                return lhs.limbs[i] < rhs.limbs[i]
            }
        }
        return false
    }

    public static func + (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        let maxCount = max(lhs.limbs.count, rhs.limbs.count)
        var result = [UInt32](repeating: 0, count: maxCount + 1)
        var carry: UInt64 = 0
        for i in 0..<maxCount {
            let a = i < lhs.limbs.count ? UInt64(lhs.limbs[i]) : 0
            let b = i < rhs.limbs.count ? UInt64(rhs.limbs[i]) : 0
            let sum = a + b + carry
            result[i] = UInt32(sum & 0xFFFF_FFFF)
            carry = sum >> 32
        }
        result[maxCount] = UInt32(carry)
        return BigUInt(limbs: result)
    }

    /// Assumes lhs >= rhs.
    public static func - (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        precondition(lhs >= rhs, "BigUInt subtraction underflow")
        var result = [UInt32](repeating: 0, count: lhs.limbs.count)
        var borrow: Int64 = 0
        for i in 0..<lhs.limbs.count {
            let a = Int64(lhs.limbs[i])
            let b = i < rhs.limbs.count ? Int64(rhs.limbs[i]) : 0
            var diff = a - b - borrow
            if diff < 0 {
                diff += 1 << 32
                borrow = 1
            } else {
                borrow = 0
            }
            result[i] = UInt32(diff)
        }
        return BigUInt(limbs: result)
    }

    public static func * (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        if lhs.isZero || rhs.isZero { return .zero }
        var result = [UInt32](repeating: 0, count: lhs.limbs.count + rhs.limbs.count)
        for i in 0..<lhs.limbs.count {
            let a = UInt64(lhs.limbs[i])
            var carry: UInt64 = 0
            for j in 0..<rhs.limbs.count {
                let prod = a * UInt64(rhs.limbs[j]) + UInt64(result[i + j]) + carry
                result[i + j] = UInt32(prod & 0xFFFF_FFFF)
                carry = prod >> 32
            }
            result[i + rhs.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: result)
    }

    public static func << (lhs: BigUInt, shift: Int) -> BigUInt {
        guard !lhs.isZero, shift > 0 else { return lhs }
        let wordShift = shift / 32
        let bitShift = shift % 32
        var result = [UInt32](repeating: 0, count: lhs.limbs.count + wordShift + (bitShift > 0 ? 1 : 0))
        if bitShift == 0 {
            for i in 0..<lhs.limbs.count {
                result[i + wordShift] = lhs.limbs[i]
            }
        } else {
            var carry: UInt32 = 0
            for i in 0..<lhs.limbs.count {
                let val = lhs.limbs[i]
                result[i + wordShift] = (val << bitShift) | carry
                carry = val >> (32 - bitShift)
            }
            result[lhs.limbs.count + wordShift] = carry
        }
        return BigUInt(limbs: result)
    }

    /// Remainder using Knuth Algorithm D (base 2^32) — runs 3072-bit SRP in milliseconds.
    public static func % (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        precondition(!rhs.isZero, "Division by zero")
        if lhs < rhs { return lhs }
        if lhs == rhs { return .zero }

        let n = rhs.limbs.count
        if n == 1 {
            let d = UInt64(rhs.limbs[0])
            var rem: UInt64 = 0
            for i in stride(from: lhs.limbs.count - 1, through: 0, by: -1) {
                rem = ((rem << 32) | UInt64(lhs.limbs[i])) % d
            }
            return BigUInt(rem)
        }

        let m = lhs.limbs.count - n
        let shift = rhs.limbs[n - 1].leadingZeroBitCount

        // Normalize v and u so top bit of v[n - 1] is 1.
        var v = [UInt32](repeating: 0, count: n)
        var u = [UInt32](repeating: 0, count: lhs.limbs.count + 1)

        if shift == 0 {
            v = rhs.limbs
            for i in 0..<lhs.limbs.count { u[i] = lhs.limbs[i] }
        } else {
            let rshift = 32 - shift
            for i in stride(from: n - 1, through: 1, by: -1) {
                v[i] = (rhs.limbs[i] << shift) | (rhs.limbs[i - 1] >> rshift)
            }
            v[0] = rhs.limbs[0] << shift

            u[lhs.limbs.count] = lhs.limbs[lhs.limbs.count - 1] >> rshift
            for i in stride(from: lhs.limbs.count - 1, through: 1, by: -1) {
                u[i] = (lhs.limbs[i] << shift) | (lhs.limbs[i - 1] >> rshift)
            }
            u[0] = lhs.limbs[0] << shift
        }

        let base: UInt64 = 1 << 32
        let vn1 = UInt64(v[n - 1])
        let vn2 = UInt64(v[n - 2])

        for j in stride(from: m, through: 0, by: -1) {
            let uTop = (UInt64(u[j + n]) << 32) | UInt64(u[j + n - 1])
            var qhat = uTop / vn1
            var rhat = uTop % vn1

            while qhat >= base || qhat * vn2 > (rhat << 32) + UInt64(u[j + n - 2]) {
                qhat -= 1
                rhat += vn1
                if rhat >= base { break }
            }

            // Multiply and subtract qhat * v from u[j ... j + n]
            var borrow: Int64 = 0
            for i in 0..<n {
                let p = qhat * UInt64(v[i])
                let diff = Int64(u[j + i]) - Int64(p & 0xFFFF_FFFF) - borrow
                u[j + i] = UInt32(bitPattern: Int32(truncatingIfNeeded: diff))
                borrow = Int64(p >> 32) - (diff >> 32)
            }
            let topDiff = Int64(u[j + n]) - borrow
            u[j + n] = UInt32(bitPattern: Int32(truncatingIfNeeded: topDiff))

            // If we subtracted too much, add v back once
            if topDiff < 0 {
                var carry: UInt64 = 0
                for i in 0..<n {
                    let sum = UInt64(u[j + i]) + UInt64(v[i]) + carry
                    u[j + i] = UInt32(sum & 0xFFFF_FFFF)
                    carry = sum >> 32
                }
                u[j + n] = u[j + n] &+ UInt32(carry)
            }
        }

        // Unnormalize remainder u[0..<n] by shifting right by `shift`
        var rem = [UInt32](repeating: 0, count: n)
        if shift == 0 {
            for i in 0..<n { rem[i] = u[i] }
        } else {
            let lshift = 32 - shift
            for i in 0..<(n - 1) {
                rem[i] = (u[i] >> shift) | (u[i + 1] << lshift)
            }
            rem[n - 1] = u[n - 1] >> shift
        }
        return BigUInt(limbs: rem)
    }

    /// Computes (self ^ exponent) mod modulus using binary square-and-multiply.
    public func powMod(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        precondition(!modulus.isZero, "Modulus cannot be zero")
        if modulus == .one { return .zero }
        var result = BigUInt.one
        var base = self % modulus
        let bits = exponent.bitWidth
        for i in 0..<bits {
            if exponent.bit(at: i) {
                result = (result * base) % modulus
            }
            if i + 1 < bits {
                base = (base * base) % modulus
            }
        }
        return result
    }
}
