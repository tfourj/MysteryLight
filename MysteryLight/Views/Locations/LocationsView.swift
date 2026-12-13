import SwiftUI

struct LocationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var savedOnly = false
    /// Countries the user opened or closed, flipped from their default.
    @State private var toggled: Set<String> = []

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
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    sortMenu
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Country, city, ISP or node ID")
        }
        .task {
            if model.proposals.isEmpty { await model.loadProposals() }
        }
    }

    // MARK: Parts

    /// Sort order, and the price limit from Settings, which also applies when connecting.
    private var sortMenu: some View {
        @Bindable var model = model
        let limited = model.preferences.maxPricePerGiB != nil

        return Menu {
            Section("Sort by") {
                Picker("Sort by", selection: $model.preferences.locationSort) {
                    ForEach(LocationSort.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.inline)
            }
            Section("Max price") {
                Picker("Max price", selection: $model.preferences.maxPricePerGiB) {
                    Text("Any price").tag(Double?.none)
                    ForEach(priceSteps, id: \.self) { step in
                        Text("Up to \(Price.perGiB(step))").tag(Double?.some(step))
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: limited ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Sort and filter")
    }

    /// Price limits to pick from: the prices nodes ask, rounded up to 0.1, plus a limit set in Settings.
    private var priceSteps: [Double] {
        var steps = Set(model.proposals.map { ($0.pricePerGiB * 10).rounded(.up) / 10 })
        if let current = model.preferences.maxPricePerGiB {
            steps.insert(current)
        }
        let sorted = steps.sorted()
        guard sorted.count > 6 else { return sorted }
        // Too many to list: keep six spread across the range.
        return (0..<6).map { sorted[$0 * (sorted.count - 1) / 5] }
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(NodeType.allCases, id: \.self) { type in
                chip(type.label, selected: model.preferences.nodeType == type) {
                    model.preferences.nodeType = type
                }
            }
            Spacer(minLength: 0)
            chip("Saved", systemImage: savedOnly ? "star.fill" : "star", selected: savedOnly) {
                savedOnly.toggle()
            }
        }
    }

    private func chip(
        _ title: String,
        systemImage: String? = nil,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption)
                }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(selected ? Color.ground : Color.textPrimary)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(selected ? Color.textPrimary : Color.control, in: .capsule)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.proposals.isEmpty {
            placeholder
        } else {
            if query.isEmpty, !savedOnly {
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
                    expanded: group.expanded != toggled.contains(group.country),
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
                CountryBadge(code: "")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Best available")
                        .foregroundStyle(Color.textPrimary)
                    Text(NodeCount.text(model.matchingProposals.count, type: model.preferences.nodeType))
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
        /// Open by default: saved nodes, and nodes found by place, ISP or ID.
        var expanded: Bool
        /// How the search matched; nil without a search.
        var rank: LocationSearch.Rank?
    }

    /// A query matching a country shows the whole country; otherwise it matches cities, regions,
    /// ISPs and node IDs and shows only those nodes.
    private var countryGroups: [CountryGroup] {
        let needle = LocationSearch.normalize(query)
        let pool = model.matchingProposals.filter { !savedOnly || model.isSaved($0.providerId) }

        let groups = Dictionary(grouping: pool, by: \.country).compactMap { country, nodes -> CountryGroup? in
            let sorted = nodes.sorted(by: nodeOrder)
            if needle.isEmpty {
                return CountryGroup(country: country, nodes: sorted, expanded: savedOnly)
            }
            if let rank = LocationSearch.rank(country: country, query: needle) {
                return CountryGroup(country: country, nodes: sorted, expanded: savedOnly, rank: rank)
            }
            let hits = sorted.compactMap { node in LocationSearch.rank(node: node, query: needle).map { (node, $0) } }
            guard let best = hits.map(\.1).min() else { return nil }
            return CountryGroup(country: country, nodes: hits.map(\.0), expanded: true, rank: best)
        }

        // Countries found by name come first, then places, then ISPs and node IDs.
        return groups.sorted { a, b in
            if let ra = a.rank, let rb = b.rank, ra != rb {
                return ra < rb
            }
            return countryOrder(a, b)
        }
    }

    private func countryOrder(_ a: CountryGroup, _ b: CountryGroup) -> Bool {
        let byName = CountryName.name(for: a.country) < CountryName.name(for: b.country)
        switch model.preferences.locationSort {
        case .name:
            return byName
        case .price:
            let pa = a.nodes.map(\.pricePerGiB).min() ?? 0
            let pb = b.nodes.map(\.pricePerGiB).min() ?? 0
            return pa != pb ? pa < pb : byName
        case .quality:
            let qa = a.nodes.map(\.quality).max() ?? 0
            let qb = b.nodes.map(\.quality).max() ?? 0
            return qa != qb ? qa > qb : byName
        case .nodes:
            return a.nodes.count != b.nodes.count ? a.nodes.count > b.nodes.count : byName
        }
    }

    /// Cheapest first when sorting by price, otherwise best quality first.
    private func nodeOrder(_ a: Proposal, _ b: Proposal) -> Bool {
        if model.preferences.locationSort == .price, a.pricePerGiB != b.pricePerGiB {
            return a.pricePerGiB < b.pricePerGiB
        }
        return a.quality > b.quality
    }

    private func toggle(_ country: String) {
        withAnimation(.snappy) {
            if toggled.contains(country) {
                toggled.remove(country)
            } else {
                toggled.insert(country)
            }
        }
    }

    /// Connects right away, switching over if a connection is already up.
    private func choose(_ target: ConnectTarget) {
        model.select(target)
        dismiss()
        Task { await model.connect() }
    }
}
