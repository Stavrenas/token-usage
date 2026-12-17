import Foundation

@main
enum Entrypoint {
    static func main() {
        if CommandLine.arguments.contains("--print") {
            let group = DispatchGroup()
            group.enter()
            Task.detached {
                let snapshot = Snapshot(providers: await UsageFetcher.fetchAll(), fetchedAt: Date())
                print(snapshot.printable())
                group.leave()
            }
            group.wait()
            return
        }
        AIUsageWidgetApp.main()
    }
}
