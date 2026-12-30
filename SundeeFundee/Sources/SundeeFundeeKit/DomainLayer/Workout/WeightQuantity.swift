import Foundation

/// A physical load, independent of the user's input or display preference.
public struct WeightQuantity: Sendable, Equatable {
    public let kilograms: Double

    private static let kilogramsPerPound = 0.45359237

    public init(value: Double, unit: WeightUnit) {
        kilograms = unit == .kg ? value : value * Self.kilogramsPerPound
    }

    public func value(in unit: WeightUnit) -> Double {
        unit == .kg ? kilograms : kilograms / Self.kilogramsPerPound
    }

    public func scaled(by multiplier: Double) -> WeightQuantity {
        WeightQuantity(value: kilograms * multiplier, unit: .kg)
    }

    /// Converts first, then rounds to the requested equipment increment.
    public func roundedValue(in unit: WeightUnit, increment: Double) -> Double {
        precondition(increment.isFinite && increment > 0, "Weight increment must be positive and finite.")
        return (value(in: unit) / increment).rounded() * increment
    }
}

/// External resistance is distinct from the athlete's body mass.
public enum MovementLoad: Sendable, Equatable {
    case external(WeightQuantity)
    case bodyweight
    case unloaded
}

/// Equipment rounding is expressed in the selected equipment/display unit.
public struct WeightIncrement: Sendable, Equatable {
    public let value: Double
    public let unit: WeightUnit

    public init(value: Double, unit: WeightUnit) {
        precondition(value.isFinite && value > 0)
        self.value = value
        self.unit = unit
    }

    public static func standard(for unit: WeightUnit) -> Self {
        Self(value: unit == .kg ? 2.5 : 5, unit: unit)
    }
}
