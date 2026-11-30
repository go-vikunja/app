import AppIntents
import SwiftUI
import WidgetKit

struct QuickAddWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: WidgetKinds.quickAdd, intent: QuickAddWidgetIntent.self, provider: QuickAddProvider()
    ) { entry in
      QuickAddView(entry: entry)
    }
    .configurationDisplayName("New task")
    .description("Opens a new task in Vikunja.")
    .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}

extension QuickAddWidgetIntent {
  var catalog: AccountCatalog? {
    guard let accountId = account.chosenId else { return Catalogs.all().first }
    return Catalogs.catalog(for: accountId)
  }
}

struct QuickAddEntry: TimelineEntry {
  var date: Date
  var title: String
  var detail: String?
  var canAdd: Bool
  var link: URL?
}

struct QuickAddProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> QuickAddEntry {
    QuickAddEntry(date: .now, title: String(localized: "New task"), canAdd: true)
  }

  func snapshot(for configuration: QuickAddWidgetIntent, in context: Context) async -> QuickAddEntry
  {
    entry(for: configuration)
  }

  func timeline(for configuration: QuickAddWidgetIntent, in context: Context) async -> Timeline<
    QuickAddEntry
  > {
    let catalog = configuration.catalog
    if catalog == nil, AppGroupStore.filesLocked {
      return Timeline(
        entries: [entry(for: configuration, locked: true)],
        policy: .after(Date().addingTimeInterval(AppGroupStore.lockedReload)))
    }
    if let key = catalog?.quickAddKey {
      SnapshotRequests.mark(key)
    }
    return Timeline(entries: [entry(for: configuration)], policy: .never)
  }

  /// Without a catalog (the app has not run, or the account was removed)
  /// the button still opens a new task in the app's active account. While
  /// the app's files are `locked`, one set to an account or a project only
  /// opens the app: its new task would go to the active account.
  func entry(for configuration: QuickAddWidgetIntent, locked: Bool = false) -> QuickAddEntry {
    if locked, configuration.account.chosenId != nil || configuration.project != nil {
      return QuickAddEntry(
        date: .now, title: String(localized: "New task"), canAdd: true, link: WidgetLinks.open())
    }
    let catalog = configuration.catalog
    let snapshot = catalog?.quickAddKey.flatMap(ListSnapshot.load(key:))
    let canAdd = catalog?.canAddTasks ?? true
    let project = configuration.project?.item
    let projectOfAccount =
      project?.accountId != nil && project?.accountId == catalog?.account.id ? project : nil
    let title = snapshot?.newTaskLabel ?? String(localized: "New task")
    guard canAdd else {
      return QuickAddEntry(
        date: .now, title: title, detail: snapshot?.empty?.title, canAdd: false,
        link: WidgetLinks.open(accountId: catalog?.account.id))
    }
    return QuickAddEntry(
      date: .now, title: title,
      detail: projectOfAccount?.title ?? (Catalogs.all().count > 1 ? catalog?.account.name : nil),
      canAdd: true,
      link: WidgetLinks.newTask(accountId: catalog?.account.id, projectId: projectOfAccount?.itemId)
    )
  }
}

struct QuickAddView: View {
  var entry: QuickAddEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    content
      .widgetURL(entry.link)
      .widgetBackground(family)
  }

  @ViewBuilder private var content: some View {
    if family == .accessoryCircular {
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "plus").font(.title2.weight(.semibold))
      }
      .accessibilityLabel(Text(entry.title))
    } else {
      VStack(alignment: .leading, spacing: 4) {
        Image(systemName: "plus.circle.fill")
          .font(.largeTitle)
          .foregroundStyle(entry.canAdd ? Color.accentColor : Color.secondary)
          .widgetAccentable()
        Spacer(minLength: 0)
        Text(entry.title).font(.headline).lineLimit(2)
        if let detail = entry.detail {
          Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
