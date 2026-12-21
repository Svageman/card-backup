import BackupCore
import SwiftUI

struct ContentView: View {
    static let size = CGSize(width: 300, height: 300)

    @ObservedObject var model: BackupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case .setup: SetupView(model: model)
            case .running(let progress): RunningView(model: model, progress: progress)
            case .finished(let result): FinishedView(model: model, result: result)
            }
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

private struct Header: View {
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
            Text(title).font(.headline)
        }
    }
}

private struct ErrorText: View {
    let message: String
    var body: some View {
        Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SetupView: View {
    @ObservedObject var model: BackupModel
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var loginItem = LoginItem.shared
    @FocusState private var nameFocused: Bool

    var body: some View {
        Header(title: model.card == nil ? "Insert a memory card" : "Back up your card")

        Form {
            Picker("Card", selection: $model.card) {
                Text("None").tag(URL?.none)
                ForEach(model.volumes) { volume in
                    Text(volume.name).tag(URL?.some(volume.url))
                }
            }
            LabeledContent("To") {
                HStack {
                    Text(model.destination?.lastPathComponent ?? "Not chosen")
                        .foregroundStyle(model.destination == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.destination?.path ?? "")
                    Button("Choose…") { model.chooseDestination() }
                }
            }
            TextField("Project", text: $model.projectName, prompt: Text("New name, or one to add to"))
                .focused($nameFocused)
                .onSubmit { if model.canStart { model.start() } }
        }
        .onAppear { nameFocused = true }

        HStack {
            Spacer()
            Button("Back Up Card") { model.start() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canStart)
        }

        // An error takes the place of the less important controls, so everything fits.
        if let message = model.errorMessage {
            ErrorText(message: message)
        } else {
            Spacer(minLength: 0)
            Divider()
            Toggle("Open quietly when I log in",
                   isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
            if let problem = loginItem.problem { ErrorText(message: problem) }
            HStack {
                if case .available = updater.state { Text("A new version is ready.") }
                if case .failed(let message) = updater.state {
                    Text(message).lineLimit(2).help(message)
                }
                Spacer()
                Button(updater.buttonTitle) { updater.buttonPressed() }.disabled(updater.isBusy)
            }
            .controlSize(.small)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct RunningView: View {
    @ObservedObject var model: BackupModel
    let progress: BackupProgress

    private var title: String {
        switch progress.stage {
        case .reading: return "Reading the card…"
        case .comparing: return "Checking earlier copies…"
        case .copying: return "Copying and checking…"
        }
    }

    var body: some View {
        Header(title: title)
        if progress.stage == .reading {
            ProgressView().progressViewStyle(.linear)
        } else {
            ProgressView(value: progress.fraction)
            HStack {
                Text(progress.fileName).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(progress.filesDone + 1) of \(progress.filesTotal)").monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        Text("Leave the card and drive plugged in. You can close this panel and the backup carries on.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        HStack {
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
            .font(.headline)
            .foregroundStyle(result.everythingMatches ? .green : .orange)

        VStack(alignment: .leading, spacing: 4) {
            Text("\(result.copied) copied and checked")
            if result.alreadyBackedUp > 0 { Text("\(result.alreadyBackedUp) already backed up, checked again") }
            if !result.everythingMatches { Text("Don't erase the card yet.").bold() }
            if model.ejected { Text("Ejected. You can take the card out.") }
        }
        .font(.callout)

        if let message = model.errorMessage { ErrorText(message: message) }

        if !result.problems.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(result.problems.prefix(200).enumerated()), id: \.offset) { _, problem in
                        VStack(alignment: .leading) {
                            Text(problem.path)
                            Text(problem.reason).foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        Spacer(minLength: 0)
        if let report = result.report {
            HStack {
                Button("Show Files") { model.show(report.deletingLastPathComponent().deletingLastPathComponent()) }
                Button("Show Report") { model.show(report) }
            }
        }
        HStack {
            Spacer()
            Button("Done") { model.startOver() }
            if result.everythingMatches && !model.ejected {
                Button("Eject Card") { model.ejectCard() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
