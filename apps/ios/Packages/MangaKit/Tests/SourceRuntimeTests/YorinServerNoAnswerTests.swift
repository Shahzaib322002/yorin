import Foundation
import Testing
@testable import SourceRuntime

struct YorinServerNoAnswerTests {
    private typealias NoAnswer = YorinServerNoAnswer

    @Test func `a remote server is named`() {
        let message = NoAnswer.message(isOnThisIPhone: false, serverName: "Home NAS", engine: .running)
        #expect(message.text == "Home NAS didn't answer. Is it running and on the same network?")
        #expect(!message.canRestart)
    }

    @Test func `the engine on this iPhone explains its state`() {
        func text(_ engine: NoAnswer.Engine) -> NoAnswer.Message {
            NoAnswer.message(isOnThisIPhone: true, serverName: "This iPhone", engine: engine)
        }
        #expect(text(.off).text.contains("is off (Settings"))
        #expect(text(.starting).text == "Extensions on this iPhone are starting… try again in a moment.")
        #expect(!text(.starting).canRestart)
        #expect(!text(.updating).canRestart)
        #expect(text(.running).text == "The CloudStream engine on this iPhone stopped.")
        #expect(text(.running).canRestart)
        #expect(text(.engineFailed("port in use")).text.contains("port in use"))
        #expect(text(.runtimeFailed("no jar")).canRestart)
    }

    @Test func `only a missing answer counts as no answer`() {
        #expect(NoAnswer.isNoAnswer(YorinServerError.failed(nil)))
        #expect(!NoAnswer.isNoAnswer(YorinServerError.failed(500)))
        #expect(!NoAnswer.isNoAnswer(YorinServerError.message("x")))
    }

    private func repo(_ ext: YorinServerExtension) -> [YorinServerRepo] {
        [YorinServerRepo(url: "https://r", name: "R", extensions: [ext])]
    }

    @Test func `an action whose answer was lost counts as done when the engine finished it`() {
        let installed = YorinServerExtension(
            internalName: "A", name: "A", version: "2", installedVersion: "2", error: nil
        )
        let fresh = YorinServerExtension(internalName: "A", name: "A", version: "2", installedVersion: nil, error: nil)
        let older = YorinServerExtension(internalName: "A", name: "A", version: "3", installedVersion: "2", error: nil)
        #expect(NoAnswer.didFinish(.install, internalName: "A", in: repo(installed)))
        #expect(!NoAnswer.didFinish(.install, internalName: "A", in: repo(fresh)))
        #expect(!NoAnswer.didFinish(.update, internalName: "A", in: repo(older)))
        #expect(NoAnswer.didFinish(.update, internalName: "A", in: repo(installed)))
        #expect(NoAnswer.didFinish(.remove, internalName: "A", in: repo(fresh)))
        #expect(!NoAnswer.didFinish(.remove, internalName: "A", in: repo(installed)))
    }

    @Test func `requests to this device get the long timeout`() {
        #expect(URLSessionYorinServerHTTP.isLoopback(host: "127.0.0.1"))
        #expect(URLSessionYorinServerHTTP.isLoopback(host: "localhost"))
        #expect(!URLSessionYorinServerHTTP.isLoopback(host: "192.168.1.5"))
        #expect(!URLSessionYorinServerHTTP.isLoopback(host: nil))
    }
}
