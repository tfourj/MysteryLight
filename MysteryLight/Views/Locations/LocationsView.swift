import SwiftUI

struct LocationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Filter: String, CaseIterable {
        case all = "All"
        case saved = "Saved"
        case residential = "Residential"
    }

    @State private var query = ""
    @State private var filter = Filter.all
    @State private var expanded: Set<String> = []

    var body: some View {
        SheetScaffold(title: "Locations") {
            ScrollView {
                LazyVStack(spacing: 8) {
                    chips
                        .padding(.bottom, 4)
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.loadProposals() }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Country, city or node")
        }
        .task {
            if model.proposals.isEmpty { await model.loadProposals() }
        }
    }

    // MARK: Parts

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(Filter.allCases, id: \.self) { item in
                Button {
                    filter = item
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(filter == item ? Color.ground : Color.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(filter == item ? Color.textPrimary : Color.control, in: .capsule)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.proposals.isEmpty {
            placeholder
        } else {
            if query.isEmpty, filter == .all {
                bestAvailableRow
            }
            let groups = countryGroups
            if groups.isEmpty {
                Text("No matches")
                    .foregroundStyle(Color.textTertiary)
                    .padding(.top, 40)
            }
            ForEach(groups, id: \.country) { group in
                CountryRow(
                    country: group.country,
                    nodes: group.nodes,
                    expanded: expanded.contains(group.country) || !query.isEmpty || filter == .saved,
                    selectedTarget: model.target,
                    onSelectCountry: { choose(ConnectTarget(country: group.country)) },
                    onToggle: { toggle(group.country) },
                    onSelectNode: { node in
                        choose(ConnectTarget(country: node.country, providerIDs: [node.providerId]))
                    },
                    isSaved: { model.isSaved($0.providerId) },
                    onToggleSaved: { model.toggleSaved($0.providerId) }
                )
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if model.proposalsLoading {
            ProgressView()
                .tint(Color.textSecondary)
                .padding(.top, 60)
        } else {
            VStack(spacing: 12) {
                Text(model.proposalsError ?? "No nodes")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    Task { await model.loadProposals() }
                }
                .foregroundStyle(Color.textPrimary)
            }
            .padding(.top, 60)
        }
    }

    private var bestAvailableRow: some View {
        Button {
            choose(ConnectTarget(country: ""))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bolt")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 32, height: 24)
                    .background(Color.line, in: .rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Best available")
                        .foregroundStyle(Color.textPrimary)
                    Text("\(model.affordableProposals.count) nodes")
                        .font(.footnote)
                        .foregroundStyle(Color.textTertiary)
                }
                Spacer()
                if model.target == ConnectTarget(country: "") {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .background(Color.row, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: Data

    private struct CountryGroup {
        var country: String
        var nodes: [Proposal]
    }

    private var countryGroups: [CountryGroup] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let nodes = model.affordableProposals.filter { node in
            switch filter {
            case .all: break
            case .saved: if !model.isSaved(node.providerId) { return false }
            case .residential: if !node.isResidential { return false }
            }
            guard !needle.isEmpty else { return true }
            return CountryName.name(for: node.country).lowercased().contains(needle)
                || node.country.lowercased() == needle
                || node.city.lowercased().contains(needle)
                || node.providerId.lowercased().contains(needle)
        }

        return Dictionary(grouping: nodes, by: \.country)
            .map { CountryGroup(country: $0.key, nodes: $0.value.sorted { $0.quality > $1.quality }) }
            .sorted { CountryName.name(for: $0.country) < CountryName.name(for: $1.country) }
    }

    private func toggle(_ country: String) {
        withAnimation(.snappy) {
            if expanded.contains(country) {
                expanded.remove(country)
            } else {
                expanded.insert(country)
            }
        }
    }

    private func choose(_ target: ConnectTarget) {
        model.select(target)
        dismiss()
    }
}
