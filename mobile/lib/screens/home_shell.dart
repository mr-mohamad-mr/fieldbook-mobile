import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../widgets/common.dart';
import 'calendar_screen.dart';
import 'conflicts_screen.dart';
import 'customers_screen.dart';
import 'services_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Sync on launch and then once a minute while the app is open.
    Future.microtask(() {
      final c = ref.read(syncControllerProvider.notifier);
      unawaited(c.sync());
      final every = ref.read(syncIntervalProvider);
      if (every != null) c.startPeriodic(every: every);
    });
  }

  @override
  Widget build(BuildContext context) {
    const pages = [CalendarScreen(), CustomersScreen(), ServicesScreen()];
    final conflicts = ref.watch(conflictsProvider).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('FieldBook'),
        actions: [
          IconButton(
            key: const ValueKey('conflicts-button'),
            tooltip: 'Sync conflicts',
            icon: Badge(
              isLabelVisible: conflicts > 0,
              label: Text('$conflicts'),
              child: const Icon(Icons.rule),
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ConflictsScreen()),
            ),
          ),
          PopupMenuButton<String>(
            key: const ValueKey('menu'),
            onSelected: (v) async {
              if (v == 'sync') {
                await ref.read(syncControllerProvider.notifier).sync();
              }
              if (v == 'signout') await _confirmSignOut();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'sync', child: Text('Sync now')),
              PopupMenuItem(value: 'signout', child: Text('Sign out')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const SyncBanner(),
          Expanded(
            child: IndexedStack(index: _index, children: pages),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'Calendar',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Customers',
          ),
          NavigationDestination(
            icon: Icon(Icons.design_services_outlined),
            selectedIcon: Icon(Icons.design_services),
            label: 'Services',
          ),
        ],
      ),
    );
  }

  Future<void> _confirmSignOut() async {
    final pending = ref.read(pendingCountProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          pending > 0
              ? '$pending change${pending == 1 ? '' : 's'} have not synced yet and will be lost.'
              : 'Local data on this device will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-signout'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok == true) {
      ref.read(syncControllerProvider.notifier).stopPeriodic();
      await ref.read(sessionProvider.notifier).signOut();
    }
  }
}
