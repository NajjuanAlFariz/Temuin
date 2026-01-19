import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirestoreService {
  FirestoreService._();
  static final FirestoreService instance = FirestoreService._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// ============================================================
  /// AUTH USER
  /// ============================================================
  User? get currentUser => _auth.currentUser;

  String _resolveMyName(User user) {
    final displayName = user.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) return displayName;

    final email = user.email?.trim();
    if (email != null && email.contains('@')) return email.split('@').first;

    return 'User';
  }

  /// ============================================================
  /// CREATE - LAPORAN BARANG HILANG
  /// ============================================================
  Future<void> createLostReport({
    required String name,
    required String category,
    required String location,
    required String description,
    required String imageUrl,
  }) async {
    final user = currentUser;
    if (user == null) throw Exception('User belum login');

    await _db.collection('lost_items').add({
      'name': name,
      'category': category,
      'location': location,
      'description': description,
      'image_url': imageUrl,
      'user_id': user.uid,
      'user_name': _resolveMyName(user),
      'status': 'active',
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  /// ============================================================
  /// CREATE - LAPORAN BARANG TEMUAN
  /// ============================================================
  Future<void> createFoundReport({
    required String name,
    required String category,
    required String location,
    String? imageUrl,
  }) async {
    final user = currentUser;
    if (user == null) throw Exception('User belum login');

    await _db.collection('found_items').add({
      'name': name,
      'category': category,
      'location': location,
      'image_url': imageUrl,
      'user_id': user.uid,
      'user_name': _resolveMyName(user),
      'status': 'active',
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  /// ============================================================
  /// GET LIST DATA
  /// ============================================================
  Stream<QuerySnapshot> getLostItems() {
    return _db
        .collection('lost_items')
        .orderBy('created_at', descending: true)
        .snapshots();
  }

  Stream<QuerySnapshot> getFoundItems() {
    return _db
        .collection('found_items')
        .orderBy('created_at', descending: true)
        .snapshots();
  }

  /// ============================================================
  /// UPDATE STATUS LAPORAN
  /// ============================================================
  Future<void> updateReportStatus({
    required String collection,
    required String docId,
    required String status,
  }) async {
    await _db.collection(collection).doc(docId).update({'status': status});
  }

  /// ============================================================
  /// ✅ HELPER: VALIDASI + NORMALISASI report_context
  /// ============================================================
  Map<String, dynamic> _normalizeReportContext({
    required String reportId,
    required String reportType, // lost|found
    Map<String, dynamic>? raw,
  }) {
    final r = raw ?? {};
    return {
      'report_id': reportId,
      'report_type': reportType,
      'title': (r['title'] ?? r['name'] ?? '-').toString(),
      'category': (r['category'] ?? '-').toString(),
      'location': (r['location'] ?? '').toString(),
      'image_url': r['image_url']?.toString(),
    };
  }

  /// ============================================================
  /// ✅ ENSURE CHAT (FIX: jangan overwrite unread_for map)
  /// ============================================================
  Future<String> ensureChatWithContext({
    required String otherUserId,
    required String otherUserName,
    required Map<String, dynamic> reportContext,
    bool seedSystemMessage = true,
  }) async {
    final me = currentUser;
    if (me == null) throw Exception('User belum login');

    final myUid = me.uid;
    final partnerUid = otherUserId.trim();
    if (partnerUid.isEmpty) throw Exception('Partner tidak valid');
    if (partnerUid == myUid)
      throw Exception('Tidak bisa chat dengan diri sendiri');

    final ids = [myUid, partnerUid]..sort();
    final chatId = '${ids[0]}_${ids[1]}';

    final chatRef = _db.collection('chats').doc(chatId);
    final myName = _resolveMyName(me);

    final chatSnap = await chatRef.get();

    if (!chatSnap.exists) {
      // ✅ chat baru: boleh set unread_for full
      await chatRef.set({
        'participants': [myUid, partnerUid],
        'participant_names': {myUid: myName, partnerUid: otherUserName},
        'context': reportContext,
        'updated_at': FieldValue.serverTimestamp(),
        'created_at': FieldValue.serverTimestamp(),
        'unread_for': {myUid: 0, partnerUid: 0},
      }, SetOptions(merge: true));
    } else {
      // ✅ chat sudah ada: JANGAN timpa unread_for
      await chatRef.set({
        'participants': [myUid, partnerUid],
        'participant_names': {myUid: myName, partnerUid: otherUserName},
        'context': reportContext,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // pastikan key unread_for ada tanpa mengubah nilainya
      await chatRef.set({
        'unread_for': {
          myUid: FieldValue.increment(0),
          partnerUid: FieldValue.increment(0),
        },
      }, SetOptions(merge: true));
    }

    if (!seedSystemMessage) return chatId;

    // seed "Chat dimulai" hanya kalau belum ada message
    final msgSnap = await chatRef.collection('messages').limit(1).get();
    if (msgSnap.docs.isEmpty) {
      final batch = _db.batch();
      final msgRef = chatRef.collection('messages').doc();

      batch.set(msgRef, {
        'text': 'Chat dimulai',
        'sender_id': myUid,
        'created_at': FieldValue.serverTimestamp(),
      });

      // ✅ receiver dapat unread +1 (dan last_sender_id wajib diisi)
      batch.set(chatRef, {
        'last_message': 'Chat dimulai',
        'last_sender_id': myUid,
        'updated_at': FieldValue.serverTimestamp(),
        'unread_for.$myUid': 0,
        'unread_for.$partnerUid': FieldValue.increment(1),
      }, SetOptions(merge: true));

      await batch.commit();
    }

    return chatId;
  }

  /// ============================================================
  /// ✅ SEND MESSAGE (UNREAD 2 ARAH AMAN)
  /// - unread_for[receiver] +1
  /// - unread_for[sender] tetap 0
  /// - last_sender_id wajib
  /// ============================================================
  Future<void> sendMessage({
    required String chatId,
    required String receiverId,
    required String text,
  }) async {
    final me = currentUser;
    if (me == null) throw Exception('User belum login');

    final senderId = me.uid;
    final msgText = text.trim();
    if (msgText.isEmpty) return;

    final chatRef = _db.collection('chats').doc(chatId);
    final msgRef = chatRef.collection('messages').doc();

    final batch = _db.batch();

    batch.set(msgRef, {
      'text': msgText,
      'sender_id': senderId,
      'created_at': FieldValue.serverTimestamp(),
    });

    batch.set(chatRef, {
      'last_message': msgText,
      'last_sender_id': senderId,
      'updated_at': FieldValue.serverTimestamp(),

      // ✅ penting: dot notation (jangan overwrite map)
      'unread_for.$receiverId': FieldValue.increment(1),
      'unread_for.$senderId': 0,
    }, SetOptions(merge: true));

    await batch.commit();
  }

  /// ============================================================
  /// ✅ MARK CHAT AS READ (saat user buka chat)
  /// ============================================================
  Future<void> markChatAsRead(String chatId) async {
    final me = currentUser;
    if (me == null) throw Exception('User belum login');

    await _db.collection('chats').doc(chatId).update({
      'unread_for.${me.uid}': 0,
    });
  }

  /// ============================================================
  /// REQUEST OWNERSHIP VERIFICATION (→ BUAT NOTIFIKASI)
  /// ============================================================
  Future<void> requestOwnershipVerification({
    required String reportId,
    required String reportType, // lost|found
    required String description,
    required String targetUserId,
  }) async {
    final user = currentUser;
    if (user == null) throw Exception('User belum login');

    // ambil data report utk report_context
    final collection = reportType == 'lost' ? 'lost_items' : 'found_items';
    final reportSnap = await _db.collection(collection).doc(reportId).get();

    Map<String, dynamic> ctx = {
      'report_id': reportId,
      'report_type': reportType,
      'title': '-',
      'category': '-',
      'location': '',
      'image_url': null,
    };

    if (reportSnap.exists) {
      final r = reportSnap.data() as Map<String, dynamic>;
      ctx = {
        'report_id': reportId,
        'report_type': reportType,
        'title': (r['name'] ?? '-').toString(),
        'category': (r['category'] ?? '-').toString(),
        'location': (r['location'] ?? '').toString(),
        'image_url': r['image_url']?.toString(),
      };
    }

    final verificationRef = await _db.collection('ownership_verifications').add(
      {
        'report_id': reportId,
        'report_type': reportType,
        'description': description,

        // pengaju
        'requester_user_id': user.uid,
        'requester_name': _resolveMyName(user),

        // penerima
        'target_user_id': targetUserId,

        // dipakai saat accept untuk header chat
        'report_context': ctx,

        'status': 'pending',
        'read': false,
        'created_at': FieldValue.serverTimestamp(),
      },
    );

    // notif untuk target user
    await _db.collection('notifications').add({
      'user_id': targetUserId,
      'type': 'ownership_request',
      'ref_id': verificationRef.id,
      'title': 'Verifikasi Kepemilikan',
      'message': 'Ada permintaan verifikasi barang',
      'read': false,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  /// ============================================================
  /// RESPON VERIFIKASI (ACCEPT / REJECT)
  /// ============================================================
  Future<void> respondOwnershipVerification({
    required String verificationId,
    required bool accepted,
  }) async {
    final user = currentUser;
    if (user == null) throw Exception('User belum login');

    final status = accepted ? 'accepted' : 'rejected';

    final ref = _db.collection('ownership_verifications').doc(verificationId);
    final snap = await ref.get();
    if (!snap.exists) return;

    final data = snap.data()!;

    final String requesterId = (data['requester_user_id'] ?? '')
        .toString()
        .trim();
    if (requesterId.isEmpty) return;

    final String requesterName = (data['requester_name'] ?? 'User').toString();

    // UPDATE status
    await ref.update({
      'status': status,
      'read': true,
      'updated_at': FieldValue.serverTimestamp(),
    });

    // notif balik ke requester
    await _db.collection('notifications').add({
      'user_id': requesterId,
      'type': 'ownership_response',
      'ref_id': verificationId,
      'title': accepted ? 'Verifikasi Diterima' : 'Verifikasi Ditolak',
      'message': accepted
          ? 'Permintaan kepemilikan diterima'
          : 'Permintaan kepemilikan ditolak',
      'read': false,
      'created_at': FieldValue.serverTimestamp(),
    });

    if (accepted) {
      final rawCtx = (data['report_context'] is Map)
          ? Map<String, dynamic>.from(data['report_context'])
          : <String, dynamic>{};

      final reportId = (data['report_id'] ?? '').toString().trim();
      final reportType = (data['report_type'] ?? '').toString().trim();

      if (reportId.isNotEmpty && reportType.isNotEmpty) {
        final ctx = _normalizeReportContext(
          reportId: reportId,
          reportType: reportType,
          raw: rawCtx,
        );

        await ensureChatWithContext(
          otherUserId: requesterId,
          otherUserName: requesterName,
          reportContext: ctx,
          seedSystemMessage: true,
        );
      }
    }
  }

  /// ============================================================
  /// NOTIFICATIONS
  /// ============================================================
  Stream<QuerySnapshot> getUserNotifications() {
    final user = currentUser;
    if (user == null) return const Stream.empty();

    return _db
        .collection('notifications')
        .where('user_id', isEqualTo: user.uid)
        .orderBy('created_at', descending: true)
        .snapshots();
  }

  Stream<int> getUnreadNotificationCount() {
    final user = currentUser;
    if (user == null) return Stream.value(0);

    return _db
        .collection('notifications')
        .where('user_id', isEqualTo: user.uid)
        .where('read', isEqualTo: false)
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  Future<void> markNotificationAsRead(String notificationId) async {
    await _db.collection('notifications').doc(notificationId).update({
      'read': true,
    });
  }
}
