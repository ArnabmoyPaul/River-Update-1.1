import 'package:flutter/material.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart';
import '../../services/hq_service.dart';
import '../../services/sync_service.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// Unread HQ comments; null = unknown/offline (badge hidden).
  int? _unread;

  @override
  void initState() {
    super.initState();
    _loadUnread();
  }

  Future<void> _loadUnread() async {
    final unread = await HqService().unreadCount();
    if (mounted) setState(() => _unread = unread);
  }

  Future<void> _logout(BuildContext context) async {
    await AuthService.instance.logout();
    if (context.mounted) {
      Navigator.of(context)
          .pushNamedAndRemoveUntil(Routes.login, (route) => false);
    }
  }

  Future<void> _refreshData(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger
        .showSnackBar(const SnackBar(content: Text('Refreshing task data…')));
    final ok = await SyncService().refreshTaskData();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(ok
              ? 'Task data refreshed.'
              : 'Refresh failed — check connection.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.parchment,
      appBar: AppBar(
        title: const Text('CMMS RIVER'),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh Data',
              onPressed: () => _refreshData(context)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(17),
        children: [
          const _ProfileCard(),
          const SizedBox(height: 17),
          _MenuCard(
            items: [
              _MenuItem(Icons.newspaper_outlined, 'Feed',
                  onTap: () => Navigator.pushNamed(context, Routes.feed)),
              // Only roles that can own reports (REPORT_CREATE) have any use
              // for submitting one or reading their own HQ inbox.
              if (AuthService.instance.can('REPORT_CREATE')) ...[
                _MenuItem(Icons.send, 'Send Reports',
                    onTap: () => Navigator.pushNamed(context, Routes.shelter)),
                _MenuItem(Icons.cloud_upload_outlined, 'Send Reports to Server',
                    onTap: () => Navigator.pushNamed(context, Routes.sync)),
                _MenuItem(Icons.mark_chat_read_outlined, 'Comments from HQ',
                    badge: (_unread ?? 0) > 0 ? '$_unread' : null,
                    onTap: () async {
                      await Navigator.pushNamed(context, Routes.hqComments);
                      _loadUnread(); // page marks them read — refresh badge
                    }),
              ],
              if (AuthService.instance.can('USER_MANAGE'))
                _MenuItem(Icons.admin_panel_settings_outlined, 'Manage Users',
                    onTap: () =>
                        Navigator.pushNamed(context, Routes.userManagement)),
              _MenuItem(Icons.power_settings_new, 'Logout',
                  onTap: () => _logout(context)),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.hairline),
      ),
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          // ponytail: placeholder for the building photo; swap in an asset
          // image when one is provided.
          Container(
            height: 120,
            decoration: BoxDecoration(
              color: AppColors.parchment,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.apartment, size: 48, color: AppColors.inkMuted48),
          ),
          const SizedBox(height: 17),
          Text(
            'Resilient Infrastructure for Adaptation and Vulnerability Reduction',
            style: text.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text('Name: ${AuthService.instance.fullName ?? '—'}',
              style: text.bodyLarge),
          Text('ID : ${AuthService.instance.userId ?? '—'}',
              style: text.bodyLarge),
          Text('Role: ${AuthService.instance.roleCode ?? '—'}',
              style: text.bodyMedium!.copyWith(color: AppColors.inkMuted48)),
          Text('App Current Version : 2.5.0', style: text.bodySmall),
        ],
      ),
    );
  }
}

class _MenuItem {
  _MenuItem(this.icon, this.label, {this.onTap, this.badge});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? badge;
}

class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.items});

  final List<_MenuItem> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) const Divider(),
            ListTile(
              leading: Icon(item.icon, color: AppColors.primary),
              title: Text(item.label,
                  style: Theme.of(context).textTheme.bodyLarge),
              trailing: item.badge != null
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 2),
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Text(item.badge!,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14)),
                    )
                  : const Icon(Icons.chevron_right,
                      color: AppColors.inkMuted48),
              onTap: item.onTap ?? () {},
            ),
          ],
        ],
      ),
    );
  }
}
