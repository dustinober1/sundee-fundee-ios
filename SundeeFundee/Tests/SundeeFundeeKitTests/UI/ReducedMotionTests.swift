import SwiftUI
import XCTest
@testable import SundeeFundeeKit

final class ReducedMotionTests: XCTestCase {
    func testAnimationIsDroppedWhenReduceMotionIsOn() {
        XCTAssertNil(Animation.linear(duration: 1).respectingReduceMotion(true))
    }

    func testAnimationIsKeptWhenReduceMotionIsOff() {
        let animation = Animation.linear(duration: 1)
        XCTAssertEqual(animation.respectingReduceMotion(false), animation)
    }
}
