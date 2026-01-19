import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../theme/app_colors.dart';

class ChatHomeScreen extends StatefulWidget {
  const ChatHomeScreen({super.key});

  @override
  State<ChatHomeScreen> createState() => _ChatHomeScreenState();
}

class _ChatHomeScreenState extends State<ChatHomeScreen> {
  final _searchController = TextEditingController();
  String _keyword = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatTime(dynamic ts) {
    if (ts == null) return '';
    if (ts is Timestamp) {
      return DateFormat('HH:mm').format(ts.toDate());
    }
    return '';
  }

  String _getPartnerUid({
    required Map<String, dynamic> data,
    required String myUid,
  }) {
    final participants = List<String>.from(data['participants'] ?? []);
    return participants.firstWhere((id) => id != myUid, orElse: () => '');
  }

  String _getPartnerName({
    required Map<String, dynamic> data,
    required String partnerUid,
  }) {
    final namesRaw = data['participant_names'];
    if (namesRaw is Map) {
      final names = Map<String, dynamic>.from(namesRaw);
      final v = names[partnerUid];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v.toString().trim();
      }
    }
    return 'User';
  }

  int _getUnreadFor({required Map<String, dynamic> data, required String uid}) {
    final unreadRaw = data['unread_for'];
    if (unreadRaw is Map) {
      final unread = Map<String, dynamic>.from(unreadRaw);
      final v = unread[uid];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? 0;
    }
    return 0;
  }

  bool _isLastFromMe({
    required Map<String, dynamic> data,
    required String myUid,
  }) {
    final lastSender = (data['last_sender_id'] ?? '').toString().trim();
    return lastSender == myUid;
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('User belum login')));
    }

    return Scaffold(
      backgroundColor: Colors.grey.shade100,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          onPressed: () => context.go('/home'),
          icon: Image.asset('assets/image/icon/arrow-back.png', width: 22),
        ),
        title: const Text('Chat', style: TextStyle(color: Colors.black)),
        centerTitle: true,
      ),
      body: Column(
        children: [
          /// SEARCH
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.grey.shade300),
              ),
              alignment: Alignment.center,
              child: TextField(
                controller: _searchController,
                onChanged: (v) {
                  setState(() {
                    _keyword = v.trim().toLowerCase();
                  });
                },
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: 'Search',
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Image.asset(
                      'assets/image/icon/search.png',
                      width: 18,
                      height: 18,
                    ),
                  ),
                ),
              ),
            ),
          ),

          /// CHAT LIST
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('chats')
                  .where('participants', arrayContains: user.uid)
                  .orderBy('updated_at', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return const Center(child: Text('Gagal memuat chat'));
                }

                final docs = snapshot.data?.docs ?? [];
                if (docs.isEmpty) {
                  return const Center(child: Text('Belum ada chat'));
                }

                final items = <_ChatItem>[];

                for (final d in docs) {
                  final data = d.data();

                  final partnerUid = _getPartnerUid(
                    data: data,
                    myUid: user.uid,
                  );
                  if (partnerUid.isEmpty) continue;

                  final partnerName = _getPartnerName(
                    data: data,
                    partnerUid: partnerUid,
                  );

                  final lastMessage = (data['last_message'] ?? '').toString();
                  final time = _formatTime(data['updated_at']);

                  final combined =
                      '${partnerName.toLowerCase()} ${lastMessage.toLowerCase()}';

                  if (_keyword.isNotEmpty && !combined.contains(_keyword)) {
                    continue;
                  }

                  final unreadMe = _getUnreadFor(data: data, uid: user.uid);
                  final unreadPartner = _getUnreadFor(
                    data: data,
                    uid: partnerUid,
                  );

                  final lastFromMe = _isLastFromMe(data: data, myUid: user.uid);

                  items.add(
                    _ChatItem(
                      chatId: d.id,
                      partnerUid: partnerUid,
                      partnerName: partnerName,
                      lastMessage: lastMessage,
                      time: time,
                      unreadMe: unreadMe,
                      unreadPartner: unreadPartner,
                      lastFromMe: lastFromMe,
                    ),
                  );
                }

                if (items.isEmpty) {
                  return const Center(child: Text('Chat tidak ditemukan'));
                }

                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final c = items[i];
                    return ChatTile(
                      name: c.partnerName,
                      lastMessage: c.lastMessage,
                      time: c.time,
                      unread: c.unreadMe, // ✅ badge = unread saya
                      showReadIcon:
                          c.lastFromMe &&
                          c.unreadPartner ==
                              0, // ✅ read icon cek unread partner
                      onTap: () {
                        context.go(
                          '/chat/detail',
                          extra: {
                            'chatId': c.chatId,
                            'partnerName': c.partnerName,
                            'partnerUid': c.partnerUid,
                          },
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatItem {
  final String chatId;
  final String partnerUid;
  final String partnerName;
  final String lastMessage;
  final String time;
  final int unreadMe;
  final int unreadPartner;
  final bool lastFromMe;

  _ChatItem({
    required this.chatId,
    required this.partnerUid,
    required this.partnerName,
    required this.lastMessage,
    required this.time,
    required this.unreadMe,
    required this.unreadPartner,
    required this.lastFromMe,
  });
}

class ChatTile extends StatelessWidget {
  final String name;
  final String lastMessage;
  final String time;
  final int unread;
  final bool showReadIcon;
  final VoidCallback onTap;

  const ChatTile({
    super.key,
    required this.name,
    required this.lastMessage,
    required this.time,
    required this.unread,
    required this.showReadIcon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: unread > 0 ? Warna.blue : Colors.grey.shade300,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
              child: Image.asset('assets/image/profile_default.png'),
            ),
            const SizedBox(width: 12),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    lastMessage,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),

            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  time,
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                if (unread > 0)
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Warna.blue,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : unread.toString(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                else if (showReadIcon)
                  Image.asset(
                    'assets/image/icon/read.png',
                    width: 20,
                    height: 20,
                  )
                else
                  const SizedBox(width: 22, height: 22),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
