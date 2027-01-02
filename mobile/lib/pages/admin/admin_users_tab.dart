import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../services/auth_service.dart';

class AdminUsersTab extends StatefulWidget {
  final String apiBaseUrl;
  const AdminUsersTab({super.key, required this.apiBaseUrl});

  @override
  State<AdminUsersTab> createState() => AdminUsersTabState();
}

class AdminUsersTabState extends State<AdminUsersTab> {
  List<Map<String, dynamic>> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/admin/users'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode != 200) {
        setState(() {
          _error = 'Failed to load users (HTTP ${res.statusCode})';
          _loading = false;
        });
        return;
      }
      final list = jsonDecode(res.body) as List<dynamic>;
      setState(() {
        _users = list.whereType<Map<String, dynamic>>().toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Error loading users: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _loadUsers,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    final currentId = AuthState.currentUser.value?.id;
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _users.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final u = _users[i];
        final id = (u['id'] as num).toInt();
        final username = u['username']?.toString() ?? '';
        final role = u['role']?.toString() ?? 'USER';
        final enabled = u['enabled'] as bool? ?? true;
        final activitiesCount = (u['activitiesCount'] as num?)?.toInt() ?? 0;
        final storageBytes = (u['storageBytes'] as num?)?.toInt() ?? 0;
        final storageLabel = storageBytes >= 1024 * 1024
            ? '${(storageBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '${(storageBytes / 1024).toStringAsFixed(0)} KB';
        final lastLoginRaw = u['lastLoginAt']?.toString();
        String lastLoginLabel = 'Never';
        if (lastLoginRaw != null && lastLoginRaw.isNotEmpty) {
          final parsed = DateTime.tryParse(lastLoginRaw)?.toLocal();
          if (parsed != null) {
            String two(int n) => n.toString().padLeft(2, '0');
            lastLoginLabel =
                '${parsed.year}-${two(parsed.month)}-${two(parsed.day)} ${two(parsed.hour)}:${two(parsed.minute)}';
          }
        }
        final isSelf = id == currentId;
        final isAdminRole = role == 'ADMIN';
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: isAdminRole
                          ? Colors.amber.withValues(alpha: 0.18)
                          : Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                      child: Icon(
                        isAdminRole ? Icons.admin_panel_settings : Icons.person_outline,
                        size: 20,
                        color: !enabled
                            ? Colors.grey
                            : isAdminRole
                                ? Colors.amber
                                : Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            username,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          Chip(
                            label: Text(role, style: const TextStyle(fontSize: 11)),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                          Chip(
                            label: Text(
                              enabled ? 'Active' : 'Disabled',
                              style: TextStyle(
                                fontSize: 11,
                                color: enabled ? Colors.greenAccent : Colors.redAccent,
                              ),
                            ),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                          if (isSelf)
                            const Chip(
                              label: Text('You', style: TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text('ID: $id', style: Theme.of(context).textTheme.bodySmall),
                    Text('Activities: $activitiesCount (~$storageLabel)', style: Theme.of(context).textTheme.bodySmall),
                    Text('Last login: $lastLoginLabel', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: Icon(enabled ? Icons.block : Icons.check_circle_outline, size: 16),
                      label: Text(enabled ? 'Disable' : 'Enable'),
                      onPressed: isSelf
                          ? null
                          : () async {
                              await http.patch(
                                Uri.parse('${widget.apiBaseUrl}/admin/users/$id'),
                                headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
                                body: jsonEncode({'enabled': !enabled}),
                              );
                              await _loadUsers();
                            },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.shield_outlined, size: 16),
                      label: Text(isAdminRole ? 'Make User' : 'Make Admin'),
                      onPressed: isSelf
                          ? null
                          : () async {
                              await http.patch(
                                Uri.parse('${widget.apiBaseUrl}/admin/users/$id'),
                                headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
                                body: jsonEncode({'role': isAdminRole ? 'USER' : 'ADMIN'}),
                              );
                              await _loadUsers();
                            },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, size: 16, color: Colors.redAccent),
                      label: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
                      onPressed: isSelf
                          ? null
                          : () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Delete user?'),
                                  content: Text('Delete "$username" and revoke all their sessions?'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                    FilledButton(
                                      style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true) return;
                              await http.delete(
                                Uri.parse('${widget.apiBaseUrl}/admin/users/$id'),
                                headers: AuthState.authHeaders(),
                              );
                              await _loadUsers();
                            },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
