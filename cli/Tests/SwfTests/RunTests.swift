import Testing
@testable import Swf

struct RunTests {
    @Test func androidRunsDebugByDefault() throws {
        let plan = androidRunPlan(release: false, device: nil)
        #expect(try Run.parse(["android"]).release == false)
        #expect(!plan.buildsReleaseApk)
        #expect(plan.arguments == ["flutter", "run"])
    }

    @Test func androidReleaseUsesReleaseApkAndDevice() throws {
        let plan = androidRunPlan(release: true, device: "emulator-5554")
        #expect(try Run.parse(["android", "--release", "--device", "emulator-5554"]).release)
        #expect(plan.buildsReleaseApk)
        #expect(plan.arguments == [
            "flutter", "run", "--release",
            "--use-application-binary=build/app/outputs/flutter-apk/app-release.apk",
            "-d", "emulator-5554"
        ])
    }
}
