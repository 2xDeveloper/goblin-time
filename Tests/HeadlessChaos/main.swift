import Foundation

// Headless chaos tests: scripted scenarios, PASS/FAIL lines.
//   bash tools/headless.sh Tests/HeadlessChaos
// Each test sets World state directly (positions, AI states, timers) and then runs the real Simulation.tick.

let started = Date()
testSlipping()
testCleaning()
testBin()
testThief()
testDasher()
testComplainer()
testFights()
testLanded()
testGoblinTime()
testSchedule()
testInspector()
testFire()
testManager()
testBiggerMap()
print("CHAOS TESTS: \(chaosPassed) passed, \(chaosFailed) failed (\(String(format: "%.1f", Date().timeIntervalSince(started)))s)")
exit(chaosFailed == 0 ? 0 : 1)
