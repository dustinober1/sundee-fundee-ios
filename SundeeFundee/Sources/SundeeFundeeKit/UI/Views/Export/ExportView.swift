import SwiftUI
import UniformTypeIdentifiers

// MARK: - ExportView
//
// Data export screen showing record category counts, export progress,
// and ShareLink for delivering the JSON file via the system share sheet.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
public struct ExportView: View {
    @StateObject private var viewModel = ExportViewModel()
    #if canImport(UIKit)
    @State private var shareFileURL: ShareFileURL?
    #endif

    public init() {}

    public var body: some View {
        List {
            dataCategoriesSection
            #if canImport(UIKit)
            coachReportSection
            #endif
            exportSection
            if let error = viewModel.errorMessage {
                errorSection(error)
            }
        }
        .navigationTitle("Export My Data")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        #if os(iOS)
        .sheet(item: $shareFileURL) { item in
            SystemShareSheet(activityItems: [item.url])
        }
        #endif
        .task {
            await viewModel.loadCategoryCountsIfNeeded()
        }
    }

    // MARK: - Data Categories Section

    private var dataCategoriesSection: some View {
        Section("Your Data") {
            if viewModel.failedSectionCount > 0 {
                Label {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        Text("This export is incomplete")
                            .font(AppTheme.Typography.labelLarge)
                        Text("\(viewModel.failedSectionCount) data "
                            + (viewModel.failedSectionCount == 1 ? "section could not" : "sections could not")
                            + " be read. Retry before exporting to try again.")
                            .font(AppTheme.Typography.bodySmall)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(AppTheme.Semantic.error)
                }

                Button {
                    Task { await viewModel.retryFailedSections() }
                } label: {
                    HStack {
                        Text("Retry Failed Sections")
                        Spacer()
                        if viewModel.isExporting {
                            ProgressView()
                                .accessibilityLabel("Retrying export")
                        }
                    }
                }
                .disabled(viewModel.isExporting)
            }

            ForEach(viewModel.exportSections) { section in
                HStack {
                    Label(section.displayName, systemImage: "doc.text")
                        .foregroundColor(AppTheme.Text.primary)

                    Spacer()

                    VStack(alignment: .trailing, spacing: AppTheme.Spacing.xs) {
                        Text("\(section.recordCount)")
                            .font(AppTheme.Typography.monoMedium)
                            .foregroundColor(AppTheme.Text.primary)
                        Text(statusTitle(for: section.status))
                            .font(AppTheme.Typography.bodySmall)
                            .foregroundColor(statusColor(for: section.status))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(section.reason ?? statusTitle(for: section.status))
            }

            if viewModel.exportSections.isEmpty && viewModel.isExporting {
                HStack {
                    ProgressView()
                    Text("Checking your data…")
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        }
    }

    private func statusTitle(for status: ExportSectionStatus) -> String {
        switch status {
        case .complete: "Complete"
        case .empty: "No records"
        case .failed: "Couldn’t load"
        case .notApplicable: "Not included"
        }
    }

    private func statusColor(for status: ExportSectionStatus) -> Color {
        switch status {
        case .failed: AppTheme.Semantic.error
        case .complete, .empty, .notApplicable: AppTheme.Text.secondary
        }
    }

    // MARK: - Coach Report Section

    #if canImport(UIKit)
    private var coachReportSection: some View {
        Section {
            Picker("Time period", selection: $viewModel.reportRange) {
                ForEach(TrainingReportRange.allCases) { range in
                    Text(range.displayName).tag(range)
                }
            }
            .accessibilityHint("Choose how far back the report covers")

            Toggle(isOn: $viewModel.includeCycleDetailInReport) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    Text("Include cycle details")
                        .foregroundColor(AppTheme.Text.primary)
                    Text("Adds cycle phase patterns and symptom notes. Off by default.")
                        .font(AppTheme.Typography.bodySmall)
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
            .accessibilityHint("Cycle phase and symptom information is left out unless you turn this on")

            Button {
                Task {
                    if let fileURL = await viewModel.generateReportPDF() {
                        shareFileURL = ShareFileURL(url: fileURL)
                    }
                }
            } label: {
                HStack {
                    Spacer()
                    if viewModel.isGeneratingReport {
                        ProgressView()
                            .padding(.trailing, AppTheme.Spacing.sm)
                            .accessibilityLabel("Preparing report")
                    }
                    Text(viewModel.isGeneratingReport ? "Preparing..." : "Share Training Report")
                        .font(AppTheme.Typography.labelLarge)
                    Spacer()
                }
                .padding(.vertical, AppTheme.Spacing.sm)
            }
            .disabled(viewModel.isGeneratingReport)
            .accessibilityHint("Generate a PDF summary to share with a coach or clinician")
        } header: {
            Text("Coach Report")
        } footer: {
            Text("A plain-language PDF summary of your training, for a coach, trainer, or clinician. "
                + "Nothing is generated or sent until you tap share.")
        }
    }
    #endif

    // MARK: - Export Section

    private var exportSection: some View {
        Section {
            Button {
                Task {
                    await viewModel.loadExportData()
                    #if canImport(UIKit)
                    if let fileURL = viewModel.generateJSONFile() {
                        await MainActor.run {
                            shareFileURL = ShareFileURL(url: fileURL)
                        }
                    }
                    #endif
                }
            } label: {
                HStack {
                    Spacer()
                    if viewModel.isExporting {
                        ProgressView()
                            .padding(.trailing, AppTheme.Spacing.sm)
                            .accessibilityLabel("Exporting data")
                    }
                    Text(viewModel.isExporting ? "Exporting..." : "Export My Data")
                        .font(AppTheme.Typography.labelLarge)
                    Spacer()
                }
                .padding(.vertical, AppTheme.Spacing.sm)
            }
            .disabled(viewModel.isExporting)
            .accessibilityHint("Generate a JSON file of all your data")
        }
    }

    // MARK: - Error Section

    private func errorSection(_ message: String) -> some View {
        Section {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(AppTheme.Semantic.error)
                Text(message)
                    .font(AppTheme.Typography.bodySmall)
                    .foregroundColor(AppTheme.Semantic.error)
            }
        }
    }
}

#if canImport(UIKit)
private struct ShareFileURL: Identifiable {
    let id = UUID()
    let url: URL
}
#endif
