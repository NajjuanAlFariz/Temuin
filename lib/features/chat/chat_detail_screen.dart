import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';

import '../../theme/app_colors.dart';
import '../../widgets/chat_product_header.dart';

class ChatDetailScreen extends StatefulWidget {
  final String chatId;
  final String partnerName;

  const ChatDetailScreen({
    super.key,
    required this.chatId,
    required this.partnerName,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();

  final _auth = FirebaseAuth.instance;
  final _db = FirebaseFirestore.instance;

  bool _sending = false;

  @override
  void initState() {
    super.initState();

    // ✅ mark read hanya ketika benar-benar masuk chat detail
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markChatRead();
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// ================= FORMAT TIME =================
  String _formatTime(dynamic ts) {
    if (ts == null) return '';
    if (ts is Timestamp) {
      return DateFormat('HH:mm').format(ts.toDate());
    }
    return '';
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  /// ============================================================
  /// ✅ SET unread_for[myUid] = 0 ketika buka chat detail
  /// ============================================================
  Future<void> _markChatRead() async {
    final me = _auth.currentUser;
    if (me == null) return;

    final chatRef = _db.collection('chats').doc(widget.chatId);

    try {
      final snap = await chatRef.get();
      final chatData = snap.data();
      if (chatData == null) return;

      final unreadRaw = chatData['unread_for'];
      final unread = (unreadRaw is Map)
          ? Map<String, dynamic>.from(unreadRaw)
          : {};

      final current = unread[me.uid];
      final currentInt = (current is int)
          ? current
          : (current is num ? current.toInt() : 0);

      if (currentInt == 0) return;

      await chatRef.set({
        'unread_for': {me.uid: 0},
      }, SetOptions(merge: true));
    } catch (_) {
      // ignore
    }
  }

  /// ============================================================
  /// ✅ Cari partner UID dari participants
  /// ============================================================
  String _getPartnerUidFromChat(Map<String, dynamic> chatData, String myUid) {
    final participants = List<String>.from(chatData['participants'] ?? []);
    return participants.firstWhere((id) => id != myUid, orElse: () => '');
  }

  /// ============================================================
  /// ✅ Stream status report untuk kunci chat jika "selesai"
  /// ============================================================
  Stream<String?> _reportStatusStream(Map<String, dynamic>? contextData) {
    if (contextData == null) return const Stream.empty();

    final reportId = (contextData['report_id'] ?? '').toString().trim();
    final reportType = (contextData['report_type'] ?? '').toString().trim();
    if (reportId.isEmpty || reportType.isEmpty) return const Stream.empty();

    final collection = reportType == 'lost' ? 'lost_items' : 'found_items';

    return _db.collection(collection).doc(reportId).snapshots().map((doc) {
      final d = doc.data();
      if (d == null) return null;
      return (d['status'] ?? 'active').toString();
    });
  }

  bool _isActiveStatus(String? status) {
    final s = (status ?? 'active').toLowerCase().trim();
    return s == 'active';
  }

  /// ================= SEND MESSAGE =================
  Future<void> _sendMessage({
    required Map<String, dynamic> chatData,
    required bool canChat,
  }) async {
    if (_sending) return;
    if (!canChat) return;

    final text = _messageController.text.trim();
    final user = _auth.currentUser;
    if (text.isEmpty || user == null) return;

    setState(() => _sending = true);
    _messageController.clear();

    try {
      final chatRef = _db.collection('chats').doc(widget.chatId);
      final msgRef = chatRef.collection('messages').doc();

      final myUid = user.uid;
      final partnerUid = _getPartnerUidFromChat(chatData, myUid);

      final batch = _db.batch();

      // 1) add message
      batch.set(msgRef, {
        'text': text,
        'sender_id': myUid,
        'created_at': FieldValue.serverTimestamp(),
      });

      // 2) update chat meta + unread_for
      batch.set(chatRef, {
        'last_message': text,
        'updated_at': FieldValue.serverTimestamp(),
        'last_sender_id': myUid,
        'unread_for': {
          myUid: 0,
          if (partnerUid.isNotEmpty) partnerUid: FieldValue.increment(1),
        },
      }, SetOptions(merge: true));

      await batch.commit();
      _scrollToBottom();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Gagal mengirim pesan')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// ================= BACK HANDLER =================
  void _handleBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/chat');
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _auth.currentUser?.uid;

    return Scaffold(
      backgroundColor: Colors.white,

      /// ================= APP BAR =================
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          onPressed: _handleBack,
          icon: Image.asset('assets/image/icon/arrow-back.png', width: 22),
        ),
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.grey.shade200,
              child: ClipOval(
                child: Image.asset(
                  'assets/image/profile_default.png',
                  width: 36,
                  height: 36,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.partnerName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),

      /// ================= BODY =================
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _db.collection('chats').doc(widget.chatId).snapshots(),
        builder: (context, chatSnap) {
          if (chatSnap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (chatSnap.hasError) {
            return const Center(child: Text('Gagal memuat chat'));
          }

          final chatData = chatSnap.data?.data();
          if (chatData == null) {
            return const Center(child: Text('Chat tidak ditemukan'));
          }

          final contextDataRaw = chatData['context'];
          final contextData = (contextDataRaw is Map)
              ? Map<String, dynamic>.from(contextDataRaw)
              : null;

          return StreamBuilder<String?>(
            stream: _reportStatusStream(contextData),
            builder: (context, statusSnap) {
              final reportStatus = statusSnap.data;
              final canChat = _isActiveStatus(reportStatus);

              return Column(
                children: [
                  /// ✅ HEADER PRODUK (tanpa location)
                  if (contextData != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                      child: ChatProductHeader(
                        title: (contextData['title'] ?? '-').toString(),
                        category: (contextData['category'] ?? '-').toString(),
                        imageUrl: contextData['image_url']?.toString(),
                        reportType: (contextData['report_type'] ?? 'lost')
                            .toString(),
                        status: (reportStatus ?? 'active').toString(),
                      ),
                    ),

                  /// ✅ Banner kalau postingan selesai
                  if (!canChat)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orange.shade200),
                        ),
                        child: Text(
                          'Postingan sudah selesai. Chat dikunci (tidak bisa mengirim pesan).',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.orange.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),

                  /// ================= CHAT LIST =================
                  Expanded(
                    child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: _db
                          .collection('chats')
                          .doc(widget.chatId)
                          .collection('messages')
                          .orderBy('created_at')
                          .snapshots(),
                      builder: (_, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }

                        if (snapshot.hasError) {
                          return const Center(
                            child: Text('Gagal memuat pesan'),
                          );
                        }

                        final messages = snapshot.data?.docs ?? [];
                        if (messages.isNotEmpty) _scrollToBottom();

                        return ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: messages.length,
                          itemBuilder: (_, i) {
                            final m = messages[i].data();
                            final isMe = m['sender_id'] == currentUserId;

                            return _ChatBubble(
                              message: (m['text'] ?? '').toString(),
                              time: _formatTime(m['created_at']),
                              isMe: isMe,
                            );
                          },
                        );
                      },
                    ),
                  ),

                  /// ================= INPUT =================
                  SafeArea(
                    top: false,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          top: BorderSide(color: Colors.grey.shade300),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(30),
                                border: Border.all(color: Colors.grey.shade300),
                              ),
                              child: TextField(
                                controller: _messageController,
                                enabled: canChat && !_sending,
                                minLines: 1,
                                maxLines: 4,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _sendMessage(
                                  chatData: chatData,
                                  canChat: canChat,
                                ),
                                decoration: InputDecoration(
                                  hintText: canChat
                                      ? 'Tulis Pesan...'
                                      : 'Chat dikunci',
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: (_sending || !canChat)
                                ? null
                                : () => _sendMessage(
                                    chatData: chatData,
                                    canChat: canChat,
                                  ),
                            child: Opacity(
                              opacity: (_sending || !canChat) ? 0.4 : 1,
                              child: Image.asset(
                                'assets/image/icon/Send.png',
                                width: 30,
                                height: 30,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// ============================================================
/// CHAT BUBBLE
/// ============================================================
class _ChatBubble extends StatelessWidget {
  final String message;
  final String time;
  final bool isMe;

  const _ChatBubble({
    required this.message,
    required this.time,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.72,
        ),
        decoration: BoxDecoration(
          color: isMe ? Warna.blue : Colors.grey.shade200,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(isMe ? 20 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 20),
          ),
        ),
        child: Column(
          crossAxisAlignment: isMe
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Text(
              message,
              style: TextStyle(
                color: isMe ? Colors.white : Colors.black,
                fontSize: 13,
              ),
            ),
            if (time.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                time,
                style: TextStyle(
                  fontSize: 10,
                  color: isMe ? Colors.white70 : Colors.black54,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
