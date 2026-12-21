import BackupCore
import SwiftUI

struct ContentView: View {
    static let size = CGSize(width: 480, height: 400)

    @ObservedObject var model: BackupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch model.phase {
            case .setup: SetupView(model: model)
            case .running(let progress): RunningView(model: model, progress: progress)
            case .finished(let result): FinishedView(model: model, result: result)
            }
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

private struct SetupView: View {
    @ObservedObject var model: BackupModel
    @ObservedObject private var updater = Updater.shared
    @FocusState private var nameFocused: Bool

    var body: some View {
        Text(model.card == nil ? "Insert a memory card" : "Back up your card")
            .font(.title2.bold())

        Form {
            Picker("Card", selection: $model.card) {
                Text("No card selected").tag(URL?.none)
                ForEach(model.volumes) { volume in
                    Text(volume.name).tag(URL?.some(volume.url))
                }
            }
            LabeledContent("Back up to") {
                HStack {
                    Text(model.destination?.lastPathComponent ?? "Not chosen yet")
                        .foregroundStyle(model.destination == nil ? .secondary : .primary)
                        .help(model.destination?.path ?? "")
                    Button("Choose…") { model.chooseDestination() }
                }
            }
            TextField("Project name", text: $model.projectName)
                .focused($nameFocused)
                .onSubmit { if model.canStart { model.start() } }
        }
        .onAppear { nameFocused = true }

        Text("Use the same project name again to add another card to that project.")
            .font(.callout)
            .foregroundStyle(.secondary)

        HStack {
            Spacer()
            Button("Back Up Card") { model.start() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canStart)
        }

        Spacer()
        HStack {
            if case .available = updater.state { Text("A new version is ready.") }
            if case .failed(let message) = updater.state {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(updater.buttonTitle) { updater.buttonPressed() }.disabled(updater.isBusy)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

private struct RunningView: View {
    @ObservedObject var model: BackupModel
    let progress: BackupProgress

    private var title: String {
        switch progress.stage {
        case .reading: return "Reading the card…"
        case .comparing: return "Checking what's already backed up…"
        case .copying: return "Copying and checking…"
        }
    }

    var body: some View {
        Text(title).font(.title2.bold())
        if progress.stage == .reading {
            ProgressView().progressViewStyle(.linear)
        } else {
            ProgressView(value: progress.fraction)
            HStack {
                Text(progress.fileName).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(progress.filesDone + 1) of \(progress.filesTotal)").monospacedDigit()
            }
            .foregroundStyle(.secondary)
        }
        HStack {
            Text("Leave the card and drive plugged in.").foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { model.cancel() }
        }
    }
}

private struct FinishedView: View {
    @ObservedObject var model: BackupModel
    let result: BackupResult

    private var title: String {
        if result.everythingMatches { return "Every file matches" }
        if result.wasCancelled { return "Backup cancelled" }
        if result.problems.isEmpty { return "No files found on this card" }
        return "Some files were not backed up"
    }

    var body: some View {
        Label(title, systemImage: result.everythingMatches ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.title2.bold())
            .foregroundStyle(result.everythingMatches ? .green : .orange)

        VStack(alignment: .leading, spacing: 6) {
            Text("\(result.copied) copied and checked")
            if result.alreadyBackedUp > 0 { Text("\(result.alreadyBackedUp) already backed up, checked again") }
            if !result.everythingMatches { Text("Keep the card as it is. Don't erase it yet.").bold() }
        }

        if !result.problems.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(result.problems.prefix(200).enumerated()), id: \.offset) { _, problem in
                        VStack(alignment: .leading) {
                            Text(problem.path)
                            Text(problem.reason).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
        }

        HStack {
            if let report = result.report {
                Button("Show Files") { model.show(report.deletingLastPathComponent().deletingLastPathComponent()) }
                Button("Show Report") { model.show(report) }
            }
            Spacer()
            if model.ejected {
                Text("Ejected. You can take the card out.").foregroundStyle(.secondary)
            } else if result.everythingMatches {
                Button("Eject Card") { model.ejectCard() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            Button("Done") { model.startOver() }
        }
    }
}
