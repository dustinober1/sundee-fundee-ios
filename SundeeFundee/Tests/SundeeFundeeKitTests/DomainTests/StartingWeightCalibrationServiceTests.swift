@testable import SundeeFundeeKit
import XCTest

final class WeightQuantityTests: XCTestCase {
    func testEquivalentInputsPreservePhysicalWeight() {
        let kilograms = WeightQuantity(value: 100, unit: .kg)
        let pounds = WeightQuantity(value: 220.462, unit: .lbs)

        XCTAssertEqual(kilograms.kilograms, pounds.kilograms, accuracy: 0.1)
    }

    func testConversionRoundTripsWithoutEquipmentRounding() {
        for unit in [WeightUnit.kg, .lbs] {
            for value in [0.0, 0.5, 10, 45, 100, 220.462, 500] {
                let quantity = WeightQuantity(value: value, unit: unit)
                XCTAssertEqual(quantity.value(in: unit), value, accuracy: 0.000_001)
            }
        }
    }

    func testDisplayConversionDoesNotChangeCanonicalQuantity() {
        let quantity = WeightQuantity(value: 100, unit: .kg)
        XCTAssertEqual(quantity.value(in: .lbs), 220.462_262, accuracy: 0.000_001)
        XCTAssertEqual(quantity.kilograms, 100)
    }

    func testEquipmentRoundingHappensAfterConversion() {
        let quantity = WeightQuantity(value: 45, unit: .lbs)
        XCTAssertEqual(quantity.roundedValue(in: .kg, increment: 2.5), 20)
        XCTAssertEqual(quantity.roundedValue(in: .lbs, increment: 5), 45)
    }

    func testScalingPreservesPhysicalEquivalenceAcrossUnits() {
        let quantity = WeightQuantity(value: 100, unit: .kg).scaled(by: 0.77)
        XCTAssertEqual(quantity.kilograms, 77, accuracy: 0.000_001)
        XCTAssertEqual(quantity.value(in: .lbs) * 0.45359237, 77, accuracy: 0.000_001)
    }
}

final class StartingWeightCalibrationServiceTests: XCTestCase {
    func testEquivalentMaxUnitsProduceTheSameKilogramPrescription() {
        let exercise = weightedExercise(name: "Back Squat", reps: 5)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let inputs: [(WeightUnit, Double)] = [(.kg, 100.0), (.lbs, 100.0 / 0.45359237)]
        let prescriptions = inputs.map { unit, weight in
            StartingWeightCalibrationService.suggestion(
                for: exercise,
                maxRecords: [
                    OneRepMaxRecord(id: "equivalent-max", exerciseName: exercise.name,
                                    weight: weight, unit: unit, date: date)
                ],
                experienceLevel: .intermediate,
                unit: .kg
            ).suggestedWeight
        }

        XCTAssertNotNil(prescriptions[0])
        XCTAssertNotNil(prescriptions[1])
        XCTAssertEqual(prescriptions[0], prescriptions[1],
                       "SF-001: the record's source unit must not change the physical prescription.")
    }

    func testKilogramStarterConvertsThePoundBaselineBeforeRounding() {
        let suggestion = StartingWeightCalibrationService.suggestion(
            for: weightedExercise(name: "Back Squat", reps: 8),
            maxRecords: [],
            experienceLevel: .beginner,
            unit: .kg
        )

        XCTAssertEqual(suggestion.unit, .kg)
        // Existing five-unit rounding is characterized here; configurable
        // equipment increments are a separate part of SF-001.
        XCTAssertEqual(suggestion.suggestedWeight, 20,
                       "SF-001: the 45 lb starter must not be relabeled as 45 kg.")
    }

    func testKnownMaxReturnsPercentageBasedLoad() {
        let exercise = weightedExercise(name: "Back Squat", reps: 5)
        let suggestion = StartingWeightCalibrationService.suggestion(
            for: exercise,
            maxRecords: [OneRepMaxRecord(id: "1", exerciseName: "Back Squat", weight: 200, unit: .lbs, date: Date())],
            experienceLevel: .intermediate,
            unit: .lbs
        )

        XCTAssertEqual(suggestion.suggestedWeight, 155)
        XCTAssertGreaterThan(suggestion.confidence, 0.8)
    }

    func testBeginnerWithoutMaxReturnsConservativeStarter() {
        let exercise = weightedExercise(name: "Back Squat", reps: 8)
        let suggestion = StartingWeightCalibrationService.suggestion(
            for: exercise,
            maxRecords: [],
            experienceLevel: .beginner,
            unit: .lbs
        )

        XCTAssertEqual(suggestion.suggestedWeight, 45)
    }

    func testExperienceLevelAdjustsSuggestedLoad() {
        let exercise = weightedExercise(name: "Back Squat", reps: 5)
        let beginnerSuggestion = StartingWeightCalibrationService.suggestion(
            for: exercise,
            maxRecords: [OneRepMaxRecord(id: "1", exerciseName: "Back Squat", weight: 200, unit: .lbs, date: Date())],
            experienceLevel: .beginner,
            unit: .lbs
        )
        let advancedSuggestion = StartingWeightCalibrationService.suggestion(
            for: exercise,
            maxRecords: [OneRepMaxRecord(id: "1", exerciseName: "Back Squat", weight: 200, unit: .lbs, date: Date())],
            experienceLevel: .advanced,
            unit: .lbs
        )

        XCTAssertNotNil(beginnerSuggestion.suggestedWeight)
        XCTAssertNotNil(advancedSuggestion.suggestedWeight)
        XCTAssertTrue((beginnerSuggestion.suggestedWeight ?? 0) < (advancedSuggestion.suggestedWeight ?? 0))
    }

    func testBodyweightExerciseReturnsGuidanceInsteadOfWeight() {
        let exercise = Exercise(
            id: "bw",
            name: "Push-Up",
            category: .accessory,
            bodyweight: 1.0,
            targetSets: [ExerciseSet(reps: 12, prescribedWeight: 0, type: .fixed)]
        )

        let suggestion = StartingWeightCalibrationService.suggestion(
            for: exercise,
            maxRecords: [],
            experienceLevel: .beginner
        )

        XCTAssertNil(suggestion.suggestedWeight)
        XCTAssertNotNil(suggestion.repsGuidance)
    }

    private func weightedExercise(name: String, reps: Int) -> Exercise {
        Exercise(
            id: UUID().uuidString,
            name: name,
            category: .compound,
            bodyweight: 0,
            targetSets: [ExerciseSet(reps: reps, prescribedWeight: 0, type: .fixed)]
        )
    }
}
