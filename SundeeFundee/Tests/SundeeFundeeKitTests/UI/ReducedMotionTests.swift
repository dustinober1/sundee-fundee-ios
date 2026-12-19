@testable import SundeeFundeeKit
import SwiftUI
import XCTest

final class ReducedMotionTests: XCTestCase {
    func testAnimationIsDroppedWhenReduceMotionIsOn() {
        XCTAssertNil(Animation.linear(duration: 1).respectingReduceMotion(true))
    }

    func testAnimationIsKeptWhenReduceMotionIsOff() {
        let animation = Animation.linear(duration: 1)
        XCTAssertEqual(animation.respectingReduceMotion(false), animation)
    }
}
