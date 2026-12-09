import Foundation

/// Run with FrameRatePolicy.swift. No UIKit: the policy is the whole decision.
@main
struct FrameRateTests {
    static func main() {
        let hz60 = FrameRatePolicy.decide(maxRefresh: 60, choice: nil, lowPowerMode: false, thermal: .nominal)
        precondition(!hz60.supports120)
        precondition(!hz60.shouldAsk)
        precondition(hz60.effective == 60)
        precondition(hz60.limitation != nil)

        let hz120 = FrameRatePolicy.decide(maxRefresh: 120, choice: nil, lowPowerMode: false, thermal: .nominal)
        precondition(hz120.supports120)
        precondition(hz120.shouldAsk)
        precondition(hz120.effective == 120)

        let chosen60 = FrameRatePolicy.decide(maxRefresh: 120, choice: 60, lowPowerMode: false, thermal: .nominal)
        precondition(!chosen60.shouldAsk)
        precondition(chosen60.effective == 60)

        let chosen120 = FrameRatePolicy.decide(maxRefresh: 120, choice: 120, lowPowerMode: false, thermal: .nominal)
        precondition(chosen120.effective == 120)
        precondition(chosen120.limitation == nil)

        let lowPower = FrameRatePolicy.decide(maxRefresh: 120, choice: 120, lowPowerMode: true, thermal: .nominal)
        precondition(lowPower.effective == 60)
        precondition(!lowPower.shouldAsk)
        precondition(lowPower.limitation?.contains("Low Power") == true)

        let critical = FrameRatePolicy.decide(maxRefresh: 120, choice: 120, lowPowerMode: false, thermal: .critical)
        precondition(critical.effective == 60)
        precondition(critical.limitation?.contains("hot") == true)

        let warm = FrameRatePolicy.decide(maxRefresh: 120, choice: 120, lowPowerMode: false, thermal: .serious)
        precondition(warm.effective == 120)
        precondition(warm.limitation != nil)

        precondition(FrameRatePolicy.normalizedChoice(90) == nil)
        precondition(FrameRatePolicy.normalizedChoice(120) == 120)
        precondition(FrameRatePolicy.normalizedChoice(nil) == nil)
        precondition(FrameRatePolicy.delivers120(measuredRefresh: 120))
        precondition(!FrameRatePolicy.delivers120(measuredRefresh: 60))

        print("Frame rate tests passed")
    }
}
