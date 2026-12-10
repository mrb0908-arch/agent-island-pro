import AgentIslandKit
import AppKit
import SwiftUI

/// A pricing row with a stable identity while its id is being edited.
private struct EditableRow: Identifiable, Equatable {
    let id = UUID()
    var price: ModelPrice
}

/// Editor for the local pricing table (pricing.json).
struct PricingSettingsView: View {
    let model: AppModel
    @State private var draft: PricingTable
    @State private var rows: [EditableRow]
    @State private var search = ""
    @State private var message: String?

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.pricing)
        _rows = State(initialValue: model.pricing.models.map { EditableRow(price: $0) })
    }

    private var edited: PricingTable {
        var table = draft
        table.models = rows.map(\.price)
        return table
    }

    private var hasChanges: Bool { edited != model.pricing }

    private var duplicateIDs: [String] {
        let ids = rows.map { PricingTable.normalize($0.price.id) }
        return Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.map(\.key).sorted()
    }

    private var visibleRows: [Binding<EditableRow>] {
        let query = search.lowercased().trimmingCharacters(in: .whitespaces)
        return $rows.filter { row in
            guard !query.isEmpty else { return true }
            let price = row.wrappedValue.price
            return price.id.lowercased().contains(query) || price.displayName.lowercased().contains(query) || price.provider.lowercased().contains(query)
        }
    }

    private func load(_ table: PricingTable) {
        draft = table
        rows = table.models.map { EditableRow(price: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("US dollars per million tokens").font(.headline)
                    Text("Costs everywhere in the app update as soon as you save. Rows marked Estimate were not published when this table was made.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                TextField("Filter", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
            }

            HStack(spacing: 6) {
                Text("Web search").font(.callout)
                TextField("", value: $draft.webSearchPerRequest, format: .number.precision(.fractionLength(0...4)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                Text("dollars per search").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let problem = model.pricingProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(SessionStatus.errored.color).lineLimit(2)
                }
            }

            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                    GridRow {
                        Text("Model").gridColumnAlignment(.leading)
                        Text("Input")
                        Text("Output")
                        Text("Cache write")
                        Text("Cache 1h")
                        Text("Cache read")
                        Text("Estimate")
                        Text("")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(visibleRows) { $row in
                        PricingRow(row: $row.price) {
                            let id = row.id
                            rows.removeAll { $0.id == id }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)

            if !duplicateIDs.isEmpty {
                Label("Two rows use the same model id: \(duplicateIDs.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(SessionStatus.errored.color)
            }

            HStack(spacing: 8) {
                Button {
                    rows.append(EditableRow(price: ModelPrice(id: "new-model", displayName: "New model", provider: "other", input: 0, output: 0, cacheWrite5m: 0, cacheWrite1h: 0, cacheRead: 0)))
                    search = ""
                } label: { Label("Add Model", systemImage: "plus") }
                Button("Reset to Defaults") {
                    if let defaults = try? PricingStore.bundledDefaults() { load(defaults) }
                }
                Button("Open pricing.json") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.pricingFileURL])
                }
                .help("For advanced edits such as long-context prices and name matching")
                Button("Reload File") {
                    model.reloadPricingFromDisk()
                    load(model.pricing)
                    message = model.pricingProblem == nil ? "Reloaded from pricing.json" : nil
                }
                Spacer()
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                Button("Revert") { load(model.pricing) }
                    .disabled(!hasChanges)
                Button("Save Changes") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasChanges || !duplicateIDs.isEmpty)
            }
        }
        .padding(20)
        .onChange(of: model.pricing) { oldValue, newValue in
            // Follow outside changes (for example Reload) unless there are unsaved edits.
            if edited == oldValue { load(newValue) }
        }
    }

    private func save() {
        var table = edited
        for index in table.models.indices {
            var row = table.models[index]
            row.id = PricingTable.normalize(row.id)
            row.input = max(0, row.input)
            row.output = max(0, row.output)
            row.cacheWrite5m = max(0, row.cacheWrite5m)
            row.cacheWrite1h = max(0, row.cacheWrite1h)
            row.cacheRead = max(0, row.cacheRead)
            table.models[index] = row
        }
        table.webSearchPerRequest = max(0, table.webSearchPerRequest)
        table.updated = LogTime.dayKey(Date())
        model.updatePricing(table)
        load(model.pricing)
        message = "Saved"
    }
}

private struct PricingRow: View {
    @Binding var row: ModelPrice
    var onDelete: () -> Void

    var body: some View {
        GridRow {
            VStack(alignment: .leading, spacing: 1) {
                TextField("Name", text: $row.displayName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                TextField("model id", text: $row.id)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                if let long = row.longContext {
                    Text("Over \(Format.tokens(long.thresholdTokens)) prompt tokens: $\(long.input.formatted()) / $\(long.output.formatted())")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 190, alignment: .leading)
            priceField($row.input)
            priceField($row.output)
            priceField($row.cacheWrite5m)
            priceField($row.cacheWrite1h)
            priceField($row.cacheRead)
            Toggle("", isOn: $row.estimate).labelsHidden().controlSize(.small)
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Remove this row")
        }
    }

    private func priceField(_ value: Binding<Double>) -> some View {
        TextField("", value: value, format: .number.precision(.fractionLength(0...4)))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .font(.system(size: 11).monospacedDigit())
            .frame(width: 64)
    }
}
