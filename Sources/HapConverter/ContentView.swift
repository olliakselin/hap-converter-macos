import AppKit
import HapCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var converter: Converter
    @State private var selection = Set<Job.ID>()
    @State private var isDropTargeted = false
    @State private var logJob: Job?

    var body: some View {
        VStack(spacing: 0) {
            settings
            Divider()
            fileList
            Divider()
            bottomBar
        }
        .dropDestination(for: URL.self) { urls, _ in
            converter.add(urls.filter(\.isFileURL))
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $logJob) { LogSheet(job: $0) }
    }

    // MARK: - Settings

    private var settings: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Text("Format").gridColumnAlignment(.trailing)
                HStack(spacing: 12) {
                    Picker("Format", selection: $converter.quality) {
                        ForEach(HapQuality.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Toggle("Alpha", isOn: $converter.alpha)
                        .toggleStyle(.checkbox)
                        .help("Keep the transparency of sources that have an alpha channel, such as ProRes 4444.")
                    Text(converter.format.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .disabled(converter.isRunning)
            }
            GridRow {
                Text("At once")
                HStack(spacing: 6) {
                    Picker("At once", selection: $converter.lanes) {
                        ForEach(Converter.laneRange, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    Text(converter.lanes == 1 ? "file at a time" : "files at once")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                    // Measured on an M2 Max: each ffmpeg already uses every core, so
                    // 4 jobs ≈ 1.6× one job, 6 ≈ 1.7×, and more adds nothing.
                    Text("· 4–6 is usually fastest")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .help("Each file already uses all CPU cores. Going above 4–6 doesn't make converting faster, it just splits the speed across more files.")
                }
            }
            GridRow {
                Text("Save to")
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text((converter.outputFolder.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(converter.outputFolder.path)
                    Button("Choose…") { converter.chooseOutputFolder() }
                        .disabled(converter.isRunning)
                    Button("Show in Finder") { converter.revealOutputFolder() }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - File list

    private var fileList: some View {
        Table(converter.jobs, selection: $selection) {
            TableColumn("File") { job in
                Text(job.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(job.source.path)
            }
            TableColumn("Status") { job in
                StatusCell(job: job)
            }
            .width(min: 200, ideal: 280)
        }
        .contextMenu(forSelectionType: Job.ID.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            converter.reveal(jobs(ids).compactMap { $0.state == .done ? $0.output : $0.source })
        }
        .onDeleteCommand {
            converter.remove(selection)
            selection = []
        }
        .overlay {
            if converter.jobs.isEmpty { emptyState }
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<Job.ID>) -> some View {
        let items = jobs(ids)
        if !items.isEmpty {
            Button("Show Converted File in Finder") {
                converter.reveal(items.compactMap { $0.state == .done ? $0.output : nil })
            }
            .disabled(!items.contains { $0.state == .done })
            Button("Show Original in Finder") { converter.reveal(items.map(\.source)) }
            if items.count == 1, let job = items.first, !job.log.isEmpty {
                Button("Show ffmpeg Log…") { logJob = job }
            }
            Divider()
            Button("Convert Again") { converter.retry(ids) }
                .disabled(!items.contains { $0.state == .failed || $0.state == .stopped })
            Button("Remove from List") {
                converter.remove(ids)
                selection.subtract(ids)
            }
        }
    }

    private func jobs(_ ids: Set<Job.ID>) -> [Job] {
        converter.jobs.filter { ids.contains($0.id) }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "film.stack")
                .font(.system(size: 40, weight: .light))
            Text("Drop videos or folders here")
                .font(.title3)
            Text("or use Add Files…")
                .font(.callout)
        }
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button {
                converter.presentOpenPanel()
            } label: {
                Label("Add Files…", systemImage: "plus")
            }
            Button("Remove") {
                converter.remove(selection)
                selection = []
            }
            .disabled(selection.isEmpty)
            Button("Clear Finished") { converter.clearFinished() }
                .disabled(converter.count(.done) == 0)

            Spacer()

            if converter.ffmpegURL == nil {
                Label("ffmpeg is missing from the app", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else {
                Text(converter.statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if converter.isRunning {
                Button("Stop") { converter.stop() }
                    .keyboardShortcut(".", modifiers: .command)
            } else {
                Button("Convert") { converter.start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!converter.canStart)
            }
        }
        .padding(12)
    }
}

private struct StatusCell: View {
    let job: Job

    var body: some View {
        switch job.state {
        case .queued:
            Text("Waiting").foregroundStyle(.secondary)
        case .converting:
            HStack(spacing: 8) {
                if let progress = job.progress {
                    ProgressView(value: progress)
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
        case .done:
            Label {
                Text("Done · \(job.format?.title ?? "")")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .help(job.output?.path ?? "")
        case .failed:
            Label {
                Text(job.error ?? "Failed").lineLimit(1)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            .help((job.error ?? "") + "\nRight-click › Show ffmpeg Log… for details.")
        case .stopped:
            Text("Stopped").foregroundStyle(.secondary)
        }
    }
}

private struct LogSheet: View {
    let job: Job
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(job.name).font(.headline)
            if let error = job.error {
                Text(error).foregroundStyle(.red)
            }
            ScrollView {
                Text(job.log)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))
            HStack {
                Spacer()
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.log, forType: .string)
                }
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 440)
    }
}
