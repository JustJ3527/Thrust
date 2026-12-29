import Foundation
import ThrustCore

// Affiche les mesures dans le terminal, pour les comparer au Moniteur d'activité.
let system = SystemSampler()
let processes = ProcessSampler()
_ = system.sample()
_ = processes.sample()
Thread.sleep(forTimeInterval: 2)
let snapshot = system.sample()
let apps = processes.sample()

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
print("\nApps les plus gourmandes (\(apps.count) au total)")
for app in apps.prefix(10) {
    print(String(format: "%6.2f Go %6.1f %%  %@  [%d proc.]%@", Double(app.memory) / 1_073_741_824, app.cpu,
                 app.name, app.processes.count, app.isProtected ? " protégée" : ""))
}
