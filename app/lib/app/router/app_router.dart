import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/router/account_bound_screen.dart';
import 'package:vikunja_mobile/app/router/pushed_pages.dart';
import 'package:vikunja_mobile/app/router/root_modal_routes.dart';
import 'package:vikunja_mobile/app/router/splash_screen.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/links/deep_link_providers.dart';
import 'package:vikunja_mobile/core/network/origin_key.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/about/presentation/about_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_settings_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/api_token_form_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/api_tokens_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/avatar_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/caldav_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/data_export_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/sessions_page.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_navigation.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_page.dart';
import 'package:vikunja_mobile/features/description_editor/application/description_target.dart';
import 'package:vikunja_mobile/features/description_editor/presentation/description_editor_page.dart';
import 'package:vikunja_mobile/features/home/presentation/account_tab.dart';
import 'package:vikunja_mobile/features/home/presentation/home_shell.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_screen.dart';
import 'package:vikunja_mobile/features/labels/presentation/label_form_page.dart';
import 'package:vikunja_mobile/features/labels/presentation/labels_page.dart';
import 'package:vikunja_mobile/features/notifications/application/notifications_onboarding.dart';
import 'package:vikunja_mobile/features/notifications/presentation/notification_setup_screen.dart';
import 'package:vikunja_mobile/features/onboarding/application/current_server.dart';
import 'package:vikunja_mobile/features/onboarding/application/previous_app.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/connect/connect_server_screen.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/overview/server_overview_screen.dart';
import 'package:vikunja_mobile/features/overview/presentation/overview_screen.dart';
import 'package:vikunja_mobile/features/privacy/presentation/privacy_page.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_edit_page.dart';
import 'package:vikunja_mobile/features/projects/presentation/manage/project_views_page.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tasks_screen.dart';
import 'package:vikunja_mobile/features/projects/presentation/project_tree_column.dart';
import 'package:vikunja_mobile/features/search/presentation/search_page.dart';
import 'package:vikunja_mobile/features/sharing/presentation/project_share_page.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/label_tasks_screen.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/saved_filter_form_page.dart';
import 'package:vikunja_mobile/features/smart_lists/presentation/smart_list_screen.dart';
import 'package:vikunja_mobile/features/sync/application/sync_status_queries.dart';
import 'package:vikunja_mobile/features/sync/presentation/first_sync_screen.dart';
import 'package:vikunja_mobile/features/tasks/presentation/edit/task_edit_page.dart';
import 'package:vikunja_mobile/features/teams/presentation/team_page.dart';
import 'package:vikunja_mobile/features/teams/presentation/teams_page.dart';
import 'package:vikunja_mobile/features/trash/presentation/trash_page.dart';
import 'package:vikunja_mobile/features/upcoming/presentation/upcoming_screen.dart';
import 'package:vikunja_mobile/features/widgets/presentation/widget_configure_page.dart';
import 'package:vikunja_mobile/features/widgets/presentation/widgets_page.dart';

part 'app_router.g.dart';

abstract final class AppRoutes {
  static const splash = '/splash';
  static const connect = '/';
  static const serverOverview = '/server';

  /// The full pull after sign-in, before [home] can show.
  static const firstSync = '/sync';

  /// The notification permissions, once per device after the first sync.
  static const notificationsSetup = '/notifications-setup';

  /// One server address's connection settings, for users and guests, signed
  /// in or not; outside [home], so that no redirect ever sends it away.
  static const connection = '/connection';

  /// The origin goes in the query, never in `extra`, which go_router drops
  /// when a refresh of the router decodes the pushed pages anew.
  static String connectionFor(OriginKey origin, {ConnectionEditor? editor}) =>
      Uri(
        path: connection,
        queryParameters: {'origin': '$origin', 'edit': ?editor?.name},
      ).toString();

  /// The editor a [connectionFor] location opens; null for the connection
  /// screen itself and for any other location.
  static ConnectionEditor? connectionEditorIn(Uri location) =>
      location.path == connection
      ? ConnectionEditor.values.asNameMap()[location.queryParameters['edit']]
      : null;

  /// The licence, the source code and the notices, for users and guests,
  /// signed in or not; outside [home] like [connection].
  static const about = '/about';

  /// The signed-in shell; it opens on [overview].
  static const home = '/home';
  static const overview = '/home/overview';
  static const upcoming = '/home/upcoming';
  static const projects = '/home/projects';
  static const account = '/home/account';

  /// [viewId] opens that view first, as a guest's link names it.
  static String project(int id, {int? viewId}) =>
      viewId == null ? '$projects/$id' : '$projects/$id?view=$viewId';

  static final _projectLocation = RegExp('^$projects/(-?\\d+)\$');

  /// The id in a [project] location without a query, as a matched location
  /// is; null for [projects] itself and any other location.
  static int? projectIdIn(String location) =>
      int.tryParse(_projectLocation.firstMatch(location)?.group(1) ?? '');

  /// Full screen over the shell, from the detail sheet; with [field] it
  /// opens scrolled to that field.
  static String taskEdit(int id, {TaskEditField? field}) => field == null
      ? '$home/tasks/$id/edit'
      : '$home/tasks/$id/edit?field=${field.name}';

  /// The description editor over the shell, from the detail sheet and the
  /// edit pages.
  static String taskDescription(int id) => '$home/tasks/$id/description';

  /// The editor over the shell for an own comment, from the detail sheet;
  /// the comment comes as the push's `extra`, a `CommentTarget`.
  static String commentEdit(int taskId, int commentId) =>
      '$home/tasks/$taskId/comments/$commentId/edit';
  static String projectDescription(int id) => '$home/project/$id/description';

  /// Full screen over the shell, from the project's menu; outside
  /// [projects], which would count them as the tab.
  static String projectEdit(int id) => '$home/project/$id/edit';
  static String projectViews(int id) => '$home/project/$id/views';
  static String projectShare(int id) => '$home/project/$id/share';

  /// The server's notifications, over the shell from the Overview's bell.
  static const inbox = '$home/inbox';

  /// Over the shell, from the search button of the Overview, Upcoming and
  /// Projects; a label found there opens [labelTasks] over it.
  static const search = '$home/search';

  /// Over the shell, from the Account tab; a label opens [labelTasks],
  /// which the search and the task sheet's label pills open too.
  static const labels = '$home/labels';
  static const labelNew = '$labels/new';
  static String labelTasks(int labelId) => '$labels/$labelId';
  static String labelEdit(int labelId) => '$labels/$labelId/edit';
  static String labelDescription(int labelId) => '$labels/$labelId/description';

  /// Over the shell, from the Account tab; a team's page also from the
  /// inbox. Its description editor comes with the team's text as the
  /// push's `extra`, a `TeamDescriptionTarget`: teams are not stored.
  static const teams = '$home/teams';
  static String team(int teamId) => '$teams/$teamId';
  static String teamDescription(int teamId) => '$teams/$teamId/description';

  /// Over the shell, from the Account tab on servers with the bin (Vikunja
  /// 2.8.0 and later): the server's trash. Closed to guests, whom the
  /// server shows no trash.
  static const trash = '$home/trash';

  /// Over the shell, from the Projects tab and a saved filter's menu.
  static const savedFilterNew = '$home/filters/new';
  static String savedFilterEdit(int pseudoProjectId) =>
      '$home/filters/$pseudoProjectId/edit';
  static String savedFilterDescription(int pseudoProjectId) =>
      '$home/filters/$pseudoProjectId/description';

  /// Over the shell, from the Account tab's profile header; the server's
  /// settings of the account, not the device's.
  static const accountSettings = '$home/account-settings';
  static const accountAvatar = '$accountSettings/avatar';
  static const accountSessions = '$accountSettings/sessions';
  static const accountApiTokens = '$accountSettings/api-tokens';
  static const accountApiTokenNew = '$accountApiTokens/new';
  static const accountCaldav = '$accountSettings/caldav';
  static const accountDataExport = '$accountSettings/data-export';

  /// Over the shell, from the Account tab: how to place the home-screen
  /// widgets, and on Android the placed ones.
  static const widgets = '$home/widgets';

  /// Over the shell, from a placed Android widget's setup (through a
  /// widget link, [fromWidget]) and the widgets page.
  static String widgetConfigure(int appWidgetId, {bool fromWidget = false}) =>
      '$widgets/configure?appWidgetId=$appWidgetId'
      '${fromWidget ? '&from=widget' : ''}';

  /// Over the shell, from the Account tab: the app lock and what the
  /// screen, notifications and widgets show. Open to link-share guests,
  /// whose device it is too.
  static const privacy = '$home/privacy';

  /// The connect screen and the server overview over the shell, for
  /// signing in to another account; pushed, so back returns to the shell.
  static const addAccount = '$home/accounts/add';
  static const addAccountServer = '$addAccount/server';

  static const List<String> _tabs = [overview, upcoming, projects, account];

  /// Whether [location] is inside one of the shell's tabs rather than a
  /// page over the shell; `/home/accounts/add` is not the Account tab.
  static bool isTab(String location) =>
      _tabs.any((tab) => location == tab || location.startsWith('$tab/'));

  /// The routes a link-share guest may open, by their full path as
  /// go_router matches them. Every other route sends a guest to [overview],
  /// so a new route stays closed to guests until it is added here;
  /// `guest_gates_test.dart` makes every route decide.
  static const Set<String> openToGuests = {
    splash,
    connect,
    serverOverview,
    firstSync,
    notificationsSetup,
    connection,
    about,
    home,
    overview,
    upcoming,
    projects,
    '$projects/:id',
    account,
    '$home/tasks/:id/edit',
    '$home/tasks/:id/description',
    '$home/tasks/:id/comments/:commentId/edit',
    search,
    '$labels/:id',
    widgets,
    '$widgets/configure',
    privacy,
    addAccount,
    addAccountServer,
  };

  /// Whether a guest is sent away from [route], a full path such as
  /// `/home/labels/:id/edit`, not a location.
  static bool isClosedToGuests(String route) => !openToGuests.contains(route);
}

/// Observes the root navigator, whose dialogs and sheets an account switch
/// closes.
@Riverpod(keepAlive: true)
RootModalRoutes rootModalRoutes(Ref ref) => RootModalRoutes();

/// Registers [_AppSchemeLinks] with the binding while it lives.
@Riverpod(keepAlive: true)
WidgetsBindingObserver appSchemeLinks(Ref ref) {
  final links = _AppSchemeLinks(
    (uri) => ref.read(deepLinkRelayProvider).accept(uri),
  );
  WidgetsBinding.instance.addObserver(links);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(links));
  return links;
}

@Riverpod(keepAlive: true)
GoRouter appRouter(Ref ref) {
  // Before the router exists: its own observer, which routes what the
  // platform pushes, registers once the app subscribes to it, so this one
  // is asked first.
  ref.watch(appSchemeLinksProvider);
  final currentServer = ValueNotifier(ref.read(currentServerProvider));
  // Only what the redirect decides by, so that a sync's progress or a stored
  // name re-checks no route; the redirect still reads the registry and the
  // status itself, because a listener notified before these may already
  // route.
  final account = ValueNotifier(_routedAccount(ref));
  final onboarded = ValueNotifier(ref.read(notificationsOnboardingProvider));
  void checkAccount() => account.value = _routedAccount(ref);
  ref
    ..listen(currentServerProvider, (_, next) => currentServer.value = next)
    ..listen(accountsProvider, (_, _) => checkAccount())
    // The status follows a switch only when it rebuilds, a frame later, and
    // may then equal the previous account's: the id's own change checks too.
    ..listen(activeAccountIdProvider, (_, _) => checkAccount())
    ..listen(syncStatusProvider, (_, _) => checkAccount())
    ..listen(previousAppDecidingProvider, (_, _) => checkAccount())
    ..listen(previousAppProvider, (_, _) => checkAccount())
    ..listen(
      notificationsOnboardingProvider,
      (_, next) => onboarded.value = next,
    )
    ..onDispose(currentServer.dispose)
    ..onDispose(account.dispose)
    ..onDispose(onboarded.dispose);

  final rootNavigatorKey = GlobalKey<NavigatorState>();
  final commentEdits = _PushedTargets<CommentTarget>();
  final teamDescriptions = _PushedTargets<TeamDescriptionTarget>();

  /// A page on the root navigator, which covers the tab bar; unless
  /// [accountBound] is false it shows nothing once another account is
  /// active.
  GoRoute overShell(
    String path,
    Widget Function(GoRouterState state) page, {
    GoRouterRedirect? redirect,
    List<RouteBase> routes = const [],
    bool accountBound = true,
  }) => GoRoute(
    path: path,
    parentNavigatorKey: rootNavigatorKey,
    redirect: redirect,
    builder: accountBound
        ? (context, state) => AccountBoundScreen(child: page(state))
        : (context, state) => page(state),
    routes: routes,
  );

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: AppRoutes.splash,
    // A link that starts the app arrives as the platform's default route;
    // the start still goes through the splash, and the deep-link source
    // reads the link itself.
    overridePlatformDefaultLocation: true,
    observers: [ref.watch(rootModalRoutesProvider), PushedPages()],
    refreshListenable: Listenable.merge([currentServer, account, onboarded]),
    redirect: (context, state) {
      // Never a route; [_AppSchemeLinks] takes these before they get here.
      if (ref.read(deepLinkRelayProvider).accept(state.uri)) {
        return AppRoutes.splash;
      }
      // Only app code could still go to a full URI; it is no route either.
      if (state.uri.hasScheme || state.uri.host.isNotEmpty) {
        return AppRoutes.splash;
      }
      final registry = ref.read(accountsProvider);
      final redirect = _redirect(
        location: state.matchedLocation,
        accounts: registry,
        previousAppDeciding: ref.read(previousAppDecidingProvider),
        syncStatus: _syncStatusOfActive(ref, registry),
        previousAppNotePending: _previousAppNotePending(
          ref,
          registry.value?.activeAccount?.id,
        ),
        notificationsOnboarded: onboarded.value,
        hasServer: currentServer.value != null,
      );
      if (redirect != null) return redirect;
      final guest = registry.value?.activeAccount?.account.isLinkShare ?? false;
      return guest && AppRoutes.isClosedToGuests(state.fullPath ?? '')
          ? AppRoutes.overview
          : null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.connect,
        builder: (context, state) => const ConnectServerScreen(),
        routes: [
          GoRoute(
            path: AppRoutes.serverOverview.substring(1),
            builder: (context, state) => const ServerOverviewScreen(),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.connection,
        builder: (context, state) {
          final query = state.uri.queryParameters;
          return ConnectionPage(
            origin: OriginKey.tryParse(query['origin'] ?? ''),
            editor: AppRoutes.connectionEditorIn(state.uri),
          );
        },
      ),
      GoRoute(
        path: AppRoutes.about,
        builder: (context, state) => const AboutPage(),
      ),
      GoRoute(
        path: AppRoutes.firstSync,
        // The shell this replaces stays mounted until the page above it has
        // finished its entrance, and the shell's global keys allow only one
        // shell at a time: a first sync that ends within an animated
        // entrance would return to a second shell beside the first.
        pageBuilder: (context, state) => NoTransitionPage(
          key: state.pageKey,
          name: state.path,
          restorationId: state.pageKey.value,
          child: const FirstSyncScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.notificationsSetup,
        builder: (context, state) => const NotificationSetupScreen(),
      ),
      GoRoute(
        path: AppRoutes.home,
        redirect: (context, state) => AppRoutes.overview,
      ),
      overShell(
        '${AppRoutes.home}/tasks/:id/edit',
        (state) => TaskEditPage(
          taskId: _idParam(state)!,
          field: TaskEditField.values
              .asNameMap()[state.uri.queryParameters['field']],
        ),
        redirect: _needsId(AppRoutes.overview),
      ),
      overShell(
        '${AppRoutes.home}/tasks/:id/description',
        (state) => DescriptionEditorPage(
          target: TaskDescriptionTarget(_idParam(state)!),
        ),
        redirect: _needsId(AppRoutes.overview),
      ),
      overShell(
        '${AppRoutes.home}/tasks/:id/comments/:commentId/edit',
        (state) =>
            DescriptionEditorPage(target: commentEdits.targetFor(state)!),
        redirect: (context, state) =>
            commentEdits.targetFor(state) == null ? AppRoutes.overview : null,
      ),
      overShell(
        '${AppRoutes.home}/project/:id/description',
        (state) => DescriptionEditorPage(
          target: ProjectDescriptionTarget(_idParam(state)!),
        ),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(
        '${AppRoutes.home}/project/:id/edit',
        (state) => ProjectEditPage(projectId: _idParam(state)!),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(
        '${AppRoutes.home}/project/:id/views',
        (state) => ProjectViewsPage(projectId: _idParam(state)!),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(
        '${AppRoutes.home}/project/:id/share',
        (state) => ProjectSharePage(projectId: _idParam(state)!),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(AppRoutes.inbox, (_) => const InboxScreen()),
      overShell(AppRoutes.search, (_) => const SearchPage()),
      overShell(
        AppRoutes.labels,
        (_) => const LabelsPage(),
        routes: [
          // Before ':id', which would take it for an id.
          overShell('new', (_) => const LabelFormPage()),
          overShell(
            ':id',
            (state) => LabelTasksScreen(labelId: _idParam(state)!),
            redirect: _needsId(AppRoutes.labels),
            routes: [
              overShell(
                'edit',
                (state) => LabelFormPage(labelId: _idParam(state)),
              ),
              overShell(
                'description',
                (state) => DescriptionEditorPage(
                  target: LabelDescriptionTarget(_idParam(state)!),
                ),
              ),
            ],
          ),
        ],
      ),
      overShell(
        AppRoutes.teams,
        (_) => const TeamsPage(),
        routes: [
          overShell(
            ':id',
            (state) => TeamPage(
              key: ValueKey(_idParam(state)),
              teamId: _idParam(state)!,
            ),
            redirect: _needsId(AppRoutes.teams),
            routes: [
              overShell(
                'description',
                (state) => DescriptionEditorPage(
                  target: teamDescriptions.targetFor(state)!,
                ),
                redirect: (context, state) =>
                    teamDescriptions.targetFor(state) == null
                    ? AppRoutes.team(_idParam(state)!)
                    : null,
              ),
            ],
          ),
        ],
      ),
      overShell(AppRoutes.trash, (_) => const TrashPage()),
      overShell(AppRoutes.savedFilterNew, (_) => const SavedFilterFormPage()),
      overShell(
        '${AppRoutes.home}/filters/:id/edit',
        (state) => SavedFilterFormPage(pseudoProjectId: _idParam(state)),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(
        '${AppRoutes.home}/filters/:id/description',
        (state) => DescriptionEditorPage(
          target: SavedFilterDescriptionTarget(_idParam(state)!),
        ),
        redirect: _needsId(AppRoutes.projects),
      ),
      overShell(
        AppRoutes.accountSettings,
        (_) => const AccountSettingsPage(),
        routes: [
          overShell('avatar', (_) => const AvatarPage()),
          overShell('sessions', (_) => const SessionsPage()),
          overShell(
            'api-tokens',
            (_) => const ApiTokensPage(),
            routes: [overShell('new', (_) => const ApiTokenFormPage())],
          ),
          overShell(
            'caldav',
            (state) => CaldavPage(
              knownTotp: TotpStatus.values.asNameMap()[state.extra],
            ),
          ),
          overShell('data-export', (_) => const DataExportPage()),
        ],
      ),
      overShell(
        AppRoutes.widgets,
        (_) => const WidgetsPage(),
        accountBound: false,
        routes: [
          overShell(
            'configure',
            (state) => WidgetConfigurePage(
              key: ValueKey(_appWidgetIdParam(state)),
              appWidgetId: _appWidgetIdParam(state)!,
              fromWidget: state.uri.queryParameters['from'] == 'widget',
            ),
            redirect: (context, state) =>
                _appWidgetIdParam(state) == null ? AppRoutes.widgets : null,
            accountBound: false,
          ),
        ],
      ),
      overShell(
        AppRoutes.privacy,
        (_) => const PrivacyPage(),
        accountBound: false,
      ),
      overShell(
        AppRoutes.addAccount,
        (_) => const ConnectServerScreen(adding: true),
        accountBound: false,
        routes: [
          overShell(
            'server',
            (_) => const ServerOverviewScreen(adding: true),
            accountBound: false,
          ),
        ],
      ),
      // Each tab keeps its own navigation stack and scroll position.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.overview,
                builder: (context, state) => const OverviewScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.upcoming,
                builder: (context, state) => const UpcomingScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.projects,
                builder: (context, state) => const ProjectsTab(),
                routes: [
                  GoRoute(
                    path: ':id',
                    redirect: _needsId(AppRoutes.projects),
                    // The page stays when only the id or the view changes
                    // (its key is the route's path); the screen must not.
                    builder: (context, state) => switch (_idParam(state)!) {
                      final id when id < 0 => SmartListScreen(
                        key: ValueKey(id),
                        pseudoProjectId: id,
                      ),
                      final id => ProjectTasksScreen(
                        key: ValueKey((id, _viewParam(state))),
                        projectId: id,
                        viewId: _viewParam(state),
                      ),
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.account,
                builder: (context, state) => const AccountTab(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
}

/// Takes every route the platform pushes, so that the router never treats
/// one as a route: a URI of the app's own scheme (a task or widget link, an
/// OAuth callback that arrived after its sign-in ended) goes to the
/// deep-link relay, anything else is dropped. Android pushes the data of
/// any intent another app sends to the exported MainActivity, whatever its
/// scheme, a bare path included; the app never navigates itself this way
/// (its links use the app's scheme, notifications, shares and shortcuts
/// their own channels). go_router's `onEnter` could block them too, but
/// with an `onEnter` every route parse is asynchronous, the first one
/// included, and the app's first frame would be empty.
final class _AppSchemeLinks with WidgetsBindingObserver {
  new(this._accept);

  final bool Function(Uri uri) _accept;

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    _accept(routeInformation.uri);
    return SynchronousFuture(true);
  }
}

/// The `:id` of a route; negative for a task created on this device and
/// not yet sent, and for a project, a list that is no project (Favorites or
/// a saved filter).
int? _idParam(GoRouterState state) =>
    int.tryParse(state.pathParameters['id'] ?? '');

/// Sends a route whose `:id` is no number to [fallback].
GoRouterRedirect _needsId(String fallback) =>
    (context, state) => _idParam(state) == null ? fallback : null;

int? _viewParam(GoRouterState state) =>
    int.tryParse(state.uri.queryParameters['view'] ?? '');

int? _appWidgetIdParam(GoRouterState state) =>
    int.tryParse(state.uri.queryParameters['appWidgetId'] ?? '');

/// Not [syncStatusProvider], which follows a change of the active account
/// only once it rebuilds.
AsyncValue<SyncStatus> _syncStatusOfActive(
  Ref ref,
  AsyncValue<AccountRegistryState> accounts,
) => switch (accounts.value?.activeAccount) {
  final entry? =>
    ref.read(accountSyncStatusProvider(entry.id)).unwrapPrevious(),
  null => const AsyncLoading(),
};

typedef _RoutedAccount = ({
  bool reading,
  bool previousAppDeciding,
  String? id,
  bool guest,
  bool statusLoading,
  bool firstSyncDue,
  bool previousAppNotePending,
});

/// Each value [_redirect] and the guest gate read of the registry and the
/// sync status; one more read there belongs here too.
_RoutedAccount _routedAccount(Ref ref) {
  final accounts = ref.read(accountsProvider);
  final active = accounts.value?.activeAccount;
  final status = _syncStatusOfActive(ref, accounts);
  return (
    reading: accountsStillOpening(accounts),
    previousAppDeciding: ref.read(previousAppDecidingProvider),
    id: active?.id,
    guest: active?.account.isLinkShare ?? false,
    statusLoading: _statusLoading(status),
    firstSyncDue: needsFirstSync(status.value),
    previousAppNotePending: _previousAppNotePending(ref, active?.id),
  );
}

/// The previous app's note waits on the first-sync screen for Continue
/// while its session was kept for the active account.
bool _previousAppNotePending(Ref ref, String? activeId) =>
    switch (ref.read(previousAppProvider).value) {
      PreviousAppState(
        note: _?,
        session: PreviousAppSessionKept(:final accountId),
      ) =>
        accountId == activeId,
      _ => false,
    };

/// The engine has not reported yet: not the same as a first sync due.
bool _statusLoading(AsyncValue<SyncStatus> status) =>
    status is AsyncLoading<SyncStatus> && !status.hasValue;

/// The account registry, the sync state and the onboarding flag are local,
/// so the start screen never waits for the network. Signed in, the shell
/// waits for the account's first full sync (and for its engine to report
/// at all), then for the notification setup, once per device; the splash
/// holds until the flag is read and the active account's engine has
/// reported, which bootstrap waits for before the first frame unless the
/// account list is slow (why: an account synced before never passes the
/// first-sync screen), and while the start decides on the previous app's
/// session. With that session kept, the first-sync screen stays after the
/// sync until its note was read.
String? _redirect({
  required String location,
  required AsyncValue<AccountRegistryState> accounts,
  required bool previousAppDeciding,
  required AsyncValue<SyncStatus> syncStatus,
  required bool previousAppNotePending,
  required AsyncValue<bool> notificationsOnboarded,
  required bool hasServer,
}) {
  if (accountsStillOpening(accounts) || previousAppDeciding) {
    return AppRoutes.splash;
  }
  final signedIn = accounts.value?.activeAccount != null;
  if (!signedIn) {
    return switch (location) {
      AppRoutes.splash ||
      AppRoutes.firstSync ||
      AppRoutes.notificationsSetup => AppRoutes.connect,
      _ when location.startsWith(AppRoutes.home) => AppRoutes.connect,
      AppRoutes.serverOverview when !hasServer => AppRoutes.connect,
      _ => null,
    };
  }
  final synced = !needsFirstSync(syncStatus.value);
  // An unreadable flag counts as onboarded: a setup screen the user cannot
  // leave would be worse than none.
  final onboarded = notificationsOnboarded.hasError
      ? true
      : notificationsOnboarded.value;
  return switch (location) {
    AppRoutes.splash when _statusLoading(syncStatus) => null,
    AppRoutes.splash when !synced => AppRoutes.firstSync,
    AppRoutes.splash => switch (onboarded) {
      null => null,
      false => AppRoutes.notificationsSetup,
      true => AppRoutes.overview,
    },
    AppRoutes.firstSync when synced && !previousAppNotePending =>
      onboarded == false ? AppRoutes.notificationsSetup : AppRoutes.overview,
    AppRoutes.notificationsSetup when !synced => AppRoutes.firstSync,
    AppRoutes.notificationsSetup when onboarded ?? true => AppRoutes.overview,
    _ when location.startsWith(AppRoutes.home) && !synced =>
      AppRoutes.firstSync,
    _ when location.startsWith(AppRoutes.home) && onboarded == false =>
      AppRoutes.notificationsSetup,
    AppRoutes.serverOverview when !hasServer => AppRoutes.connect,
    _ => null,
  };
}

/// The comment or team an editor page was pushed with. go_router drops an
/// `extra` it cannot store as JSON when a refresh of the router (a sign-in
/// or out, a server change, the notification setup) decodes the pushed
/// pages anew, and would then send the open editor away.
final class _PushedTargets<T extends DescriptionTarget> {
  String? _location;
  T? _target;

  T? targetFor(GoRouterState state) {
    if (state.extra case final T target) {
      _location = state.matchedLocation;
      _target = target;
      return target;
    }
    return state.matchedLocation == _location ? _target : null;
  }
}
