import MurmelCore
import SwiftUI

struct Sidebar: View {
    @Bindable var model: AppModel
    @AppStorage("showsSidebar") private var showsSidebar = true
    @State private var isTargeted: Project.ID?
    @State private var isNewTargeted = false

    /// Nil while something lies on top of the pages.
    private var current: Page? { model.search.isEmpty ? model.page : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                SidebarButton(showsSidebar: $showsSidebar)
            }
            .padding(.trailing, 10).frame(height: 44)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            HStack(spacing: 8) {
                Logo(size: 25)
                Text("Murmel").font(.system(size: 19, weight: .semibold))
            }
            .padding(EdgeInsets(top: 4, leading: 18, bottom: 14, trailing: 12))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Page.main, id: \.self) { page in
                        SidebarRow(name: page.name, isSelected: current == page) { Image(systemName: page.symbol) } open: { model.show(page) }
                    }
                    projects
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            SetupCard(model: model).padding(EdgeInsets(top: 6, leading: 10, bottom: 8, trailing: 10))
            VStack(alignment: .leading, spacing: 2) {
                StatusLine(model: model)
                SidebarRow(name: "Settings", isSelected: false) { Image(systemName: "gearshape") } open: { model.settings = .general }
                SidebarRow(name: "Help", isSelected: false) { Image(systemName: "questionmark.circle") } open: { model.settings = .help }
            }
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 12, trailing: 10))
        }
    }

    @ViewBuilder private var projects: some View {
        let known = Set(model.entries.map(\.id))
        HStack {
            Text("Projects").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Button("New Project", systemImage: "plus") { model.createProject() }
                .labelStyle(.iconOnly).buttonStyle(.quiet).font(.system(size: 12)).help("New project. You can also drop something here.")
        }
        .padding(EdgeInsets(top: 14, leading: 9, bottom: 2, trailing: 4))
        .background(Theme.accent.opacity(isNewTargeted ? 0.18 : 0), in: .rect(cornerRadius: 8))
        .takesDrops(isTargeted: $isNewTargeted) { model.createProject(with: $0) }
        ForEach(model.projects.all) { project in
            let count = project.items.count(where: known.contains) + (model.projects.files[project.id]?.count ?? 0)
            SidebarRow(name: project.name, count: count, isSelected: current == .project(project.id)) {
                Image(systemName: "folder.fill").foregroundStyle(project.color.color)
            } open: { model.show(.project(project.id)) }
                .background(project.color.color.opacity(isTargeted == project.id ? 0.25 : 0), in: .rect(cornerRadius: 9))
                .takesDrops(isTargeted: Binding(
                    get: { isTargeted == project.id },
                    set: { isOver in
                        if isOver { isTargeted = project.id } else if isTargeted == project.id { isTargeted = nil }
                    })
                ) { model.projects.drop($0, on: project) }
                .contextMenu { ProjectActions(model: model, project: project) }
        }
        if model.projects.all.isEmpty {
            Text("Drop notes, meetings or files here").font(.system(size: 11.5)).foregroundStyle(.tertiary).padding(.leading, 9).padding(.top, 2)
        }
    }
}

private struct SidebarRow<Icon: View>: View {
    let name: String
    var count = 0
    let isSelected: Bool
    @ViewBuilder let icon: Icon
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                icon.font(.system(size: 13)).frame(width: 18)
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 9).frame(height: 32)
            .background(Theme.ink.opacity(isSelected ? 0.09 : isHovered ? 0.045 : 0), in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Says why Murmel does not work yet. Nothing to see once it does.
private struct StatusLine: View {
    let model: AppModel

    var body: some View {
        switch model.status {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Loading models…")
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.leading, 11).padding(.bottom, 4)
        case .failed(let reason):
            Text(reason).font(.system(size: 11.5)).foregroundStyle(Theme.orange).lineLimit(5).textSelection(.enabled).padding(.horizontal, 9).padding(.bottom, 4)
        case .ready: EmptyView()
        }
    }
}

/// What is still to do before everything works. Goes away when it is done.
private struct SetupCard: View {
    let model: AppModel
    @State private var granted = Permission.granted

    private struct Step: Identifiable {
        let id: String
        let isDone: Bool
        let run: () -> Void
    }

    private var steps: [Step] {
        Permission.required.map { permission in
            Step(id: permission.shortTitle, isDone: granted.contains(permission)) { Task { await permission.request() } }
        } + [
            Step(id: "First dictation", isDone: !model.history.dictations.isEmpty) { model.show(.home) },
            Step(id: Permission.calendar.shortTitle, isDone: granted.contains(.calendar)) { Task { await Permission.calendar.request() } },
        ]
    }

    var body: some View {
        let steps = steps, done = steps.count(where: \.isDone)
        VStack(spacing: 0) {
            if done < steps.count, !model.preferences.closedBanners.contains("setup") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Set up Murmel").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        // What is required cannot be put aside.
                        if Permission.required.allSatisfy(granted.contains) {
                            Button("Hide", systemImage: "xmark") { model.preferences.closedBanners.insert("setup") }
                                .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        }
                    }
                    GeometryReader { proxy in
                        Capsule().fill(Theme.soft).overlay(alignment: .leading) {
                            Capsule().fill(Theme.accent).frame(width: proxy.size.width * CGFloat(done) / CGFloat(steps.count))
                        }
                    }
                    .frame(height: 4)
                    ForEach(steps) { step in
                        Button(action: step.run) {
                            HStack(spacing: 8) {
                                Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(step.isDone ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                                Text(step.id).foregroundStyle(step.isDone ? .secondary : .primary).lineLimit(1)
                            }
                            .font(.system(size: 12)).contentShape(.rect)
                        }
                        .buttonStyle(.plain).disabled(step.isDone)
                        .accessibilityValue(step.isDone ? "Done" : "To do")
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).card(12)
            }
        }
        .watchesPermissions($granted) { Permission.granted }
    }
}
