import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

// --- 全局颜色定义 ---
const appBg = Color(0xFFFDF8F0); 
const paperColor = Color(0xFFF9EBC8); 
const inkColor = Color(0xFF3A2D28); 
const accentColor = Color(0xFFD8A48F); 

const defaultReplyCards = <String>[
  '今天的风很轻', '把你的心事轻轻托起', '我在很远的地方', '也听见了',
  '请慢慢来', '不必着急', '你写下的每一个字', '我都收好了', '如果累了',
  '就靠在我这里', '我会在', '时间的缝隙里', '等你', '想告诉你', '你很重要',
];

// --- 数据模型 ---
class Letter {
  final String id;
  final String content;
  final String? imagePath;
  final int createdAt;
  final int replyDueAt;
  final String replyContent;
  final int opened;
  final int isFromPartner; // 0: 你写的，1: 他写的

  const Letter({
    required this.id, required this.content, required this.imagePath,
    required this.createdAt, required this.replyDueAt,
    required this.replyContent, required this.opened, required this.isFromPartner,
  });

  bool get isOpened => opened == 1;
  bool get isFromHim => isFromPartner == 1;
  bool get isReady => isFromHim || DateTime.now().millisecondsSinceEpoch >= replyDueAt;
  DateTime get created => DateTime.fromMillisecondsSinceEpoch(createdAt);
  DateTime get due => DateTime.fromMillisecondsSinceEpoch(replyDueAt);

  Map<String, Object?> toMap() => {
        'id': id, 'content': content, 'imagePath': imagePath,
        'createdAt': createdAt, 'replyDueAt': replyDueAt,
        'replyContent': replyContent, 'opened': opened, 'isFromPartner': isFromPartner,
      };

  factory Letter.fromMap(Map<String, Object?> map) => Letter(
        id: map['id'] as String, content: map['content'] as String,
        imagePath: map['imagePath'] as String?, createdAt: map['createdAt'] as int,
        replyDueAt: map['replyDueAt'] as int, replyContent: map['replyContent'] as String,
        opened: map['opened'] as int, isFromPartner: map['isFromPartner'] as int? ?? 0,
      );
}

class Memo {
  final String id;
  final String content;
  final int createdAt;
  final int colorIndex;

  const Memo({
    required this.id, required this.content,
    required this.createdAt, required this.colorIndex,
  });

  DateTime get created => DateTime.fromMillisecondsSinceEpoch(createdAt);

  Map<String, Object?> toMap() => {
        'id': id, 'content': content,
        'createdAt': createdAt, 'colorIndex': colorIndex,
      };

  factory Memo.fromMap(Map<String, Object?> map) => Memo(
        id: map['id'] as String, content: map['content'] as String,
        createdAt: map['createdAt'] as int, colorIndex: map['colorIndex'] as int,
      );
}

class WordCard {
  final String id;
  final String content;

  const WordCard({required this.id, required this.content});

  Map<String, Object?> toMap() => {'id': id, 'content': content};
  factory WordCard.fromMap(Map<String, Object?> map) => WordCard(
        id: map['id'] as String, content: map['content'] as String,
      );
}

// --- 数据库 ---
class DB {
  static Database? _db;

  static Future<Database> get db async {
    if (_db != null) return _db!;
    final path = p.join(await getDatabasesPath(), 'wind_letters.db');
    _db = await openDatabase(
      path,
      version: 4, // 升级到 4，新增 isFromPartner 字段
      onCreate: (db, version) async => await _createTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('CREATE TABLE memos(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL, colorIndex INTEGER NOT NULL)');
        }
        if (oldVersion < 3) {
          await db.execute('CREATE TABLE word_cards(id TEXT PRIMARY KEY, content TEXT NOT NULL)');
        }
        if (oldVersion < 4) {
          await db.execute('ALTER TABLE letters ADD COLUMN isFromPartner INTEGER NOT NULL DEFAULT 0');
        }
      },
    );
    return _db!;
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('CREATE TABLE letters(id TEXT PRIMARY KEY, content TEXT NOT NULL, imagePath TEXT, createdAt INTEGER NOT NULL, replyDueAt INTEGER NOT NULL, replyContent TEXT NOT NULL, opened INTEGER NOT NULL, isFromPartner INTEGER NOT NULL DEFAULT 0)');
    await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    await db.execute('CREATE TABLE memos(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL, colorIndex INTEGER NOT NULL)');
    await db.execute('CREATE TABLE word_cards(id TEXT PRIMARY KEY, content TEXT NOT NULL)');
  }

  static Future<void> insertLetter(Letter letter) async => (await db).insert('letters', letter.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<List<Letter>> getLetters() async => (await (await db).query('letters', orderBy: 'createdAt DESC')).map(Letter.fromMap).toList();
  static Future<void> markOpened(String id) async => (await db).update('letters', {'opened': 1}, where: 'id = ?', whereArgs: [id]);

  static Future<void> insertMemo(Memo memo) async => (await db).insert('memos', memo.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<List<Memo>> getMemos() async => (await (await db).query('memos', orderBy: 'createdAt DESC')).map(Memo.fromMap).toList();

  static Future<void> insertWordCard(WordCard card) async => (await db).insert('word_cards', card.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<void> updateWordCard(WordCard card) async => (await db).update('word_cards', card.toMap(), where: 'id = ?', whereArgs: [card.id]);
  static Future<List<WordCard>> getWordCards() async => (await (await db).query('word_cards')).map(WordCard.fromMap).toList();
  static Future<void> deleteWordCard(String id) async => (await db).delete('word_cards', where: 'id = ?', whereArgs: [id]);
  
  static Future<void> deleteWordCards(List<String> ids) async {
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(',');
    await (await db).delete('word_cards', where: 'id IN ($placeholders)', whereArgs: ids);
  }

  static Future<String> getSetting(String key, String fallback) async {
    final rows = await (await db).query('settings', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? fallback : rows.first['value'] as String;
  }
  static Future<void> setSetting(String key, String value) async => (await db).insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
}

// --- 核心：回信生成器 ---
Future<String> generateReply() async {
  final customCards = await DB.getWordCards();
  final List<String> sourceList = customCards.isNotEmpty 
      ? customCards.map((e) => e.content).toList() 
      : List.from(defaultReplyCards);

  final partnerName = await DB.getSetting('partnerName', '高维的你');
  final rnd = Random();
  final cards = List<String>.from(sourceList)..shuffle(rnd);
  final count = min(cards.length, 5 + rnd.nextInt(8));
  final picked = cards.take(count).toList();

  final buffer = StringBuffer('致 我亲爱的：\n\n');
  for (var i = 0; i < picked.length; i++) {
    buffer.write(picked[i]);
    if (i == picked.length - 1) buffer.write('。');
    else if (i % 3 == 2) buffer.write('。\n');
    else buffer.write('，');
  }
  buffer.write('\n\n——$partnerName');
  return buffer.toString();
}

// --- 生成他主动寄来的信 ---
Future<Letter> generateIncomingLetter() async {
  final reply = await generateReply();
  final now = DateTime.now();
  return Letter(
    id: Uuid().v4(),
    content: '风带来了一封他的信。', // 摘要
    imagePath: null,
    createdAt: now.millisecondsSinceEpoch,
    replyDueAt: now.millisecondsSinceEpoch, // 不需要等
    replyContent: reply,
    opened: 0, // 未读状态
    isFromPartner: 1, // 标记为他的来信
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WindLetterApp());
}

class WindLetterApp extends StatelessWidget {
  const WindLetterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '风の手帐信箱',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: accentColor),
        scaffoldBackgroundColor: appBg,
        appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, elevation: 0, centerTitle: true, foregroundColor: inkColor),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(fontFamily: 'serif', color: inkColor),
          bodyMedium: TextStyle(fontFamily: 'serif', color: inkColor),
          titleLarge: TextStyle(fontFamily: 'serif', color: inkColor, fontWeight: FontWeight.bold),
        ),
      ),
      home: const MainNavigation(),
    );
  }
}

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});
  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;
  final List<Widget> _pages = [const MailboxScreen(), const MemoScreen()];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _pages[_currentIndex],
      bottomNavigationBar: NavigationBar(
        backgroundColor: paperColor.withOpacity(0.9),
        indicatorColor: accentColor.withOpacity(0.3),
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) => setState(() => _currentIndex = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.mail_outline), label: '信箱'),
          NavigationDestination(icon: Icon(Icons.book_outlined), label: '手帐'),
        ],
      ),
    );
  }
}

// ================= 信箱页面 =================
class MailboxScreen extends StatefulWidget {
  const MailboxScreen({super.key});
  @override
  State<MailboxScreen> createState() => _MailboxScreenState();
}

class _MailboxScreenState extends State<MailboxScreen> {
  List<Letter> _letters = [];
  bool _loading = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _checkAndGenerateIncoming(); // 每次打开APP检查惊喜
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // 惊喜掉落逻辑
  Future<void> _checkAndGenerateIncoming() async {
    // 每天最多触发一次
    final lastIncomingStr = await DB.getSetting('lastIncomingDate', '0');
    final lastDate = int.tryParse(lastIncomingStr) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    
    // 如果距离上次超过 12 小时，且有 15% 几率触发
    if (now - lastDate > 12 * 60 * 60 * 1000) {
      if (Random().nextDouble() < 0.15) { 
        final letter = await generateIncomingLetter();
        await DB.insertLetter(letter);
        await DB.setSetting('lastIncomingDate', now.toString());
      }
    }
  }

  Future<void> _load() async {
    final list = await DB.getLetters();
    if (mounted) setState(() { _letters = list; _loading = false; });
  }

  Future<void> _compose() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ComposeLetterPage()));
    _load();
  }

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsPage()));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Letters', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, letterSpacing: 2)),
                        Text('信件 · 慢一点的话', style: TextStyle(fontSize: 12, color: Colors.brown)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: _compose, icon: const Icon(Icons.edit_outlined)),
                  IconButton(onPressed: _openSettings, icon: const Icon(Icons.settings_outlined)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _letters.isEmpty
                      ? const Center(child: Text('信箱空空的，写一封吧。'))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                          itemCount: _letters.length,
                          itemBuilder: (context, index) {
                            final letter = _letters[index];
                            return Transform.translate(
                              offset: Offset(0, index * 5.0),
                              child: Transform.scale(
                                scale: 1 - (index * 0.02).clamp(0, 0.1),
                                child: _buildLetterCard(letter),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLetterCard(Letter letter) {
    final isFromHim = letter.isFromHim;
    
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LetterDetailPage(letter: letter))).then((_) => _load()),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: isFromHim ? const Color(0xFFFFF4E5) : paperColor, // 他的信纸张颜色略有不同
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: isFromHim ? accentColor.withOpacity(0.5) : Colors.brown.withOpacity(0.1)),
          boxShadow: [BoxShadow(color: Colors.brown.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 5))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(DateFormat('dd').format(letter.created), style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w300, height: 0.9)),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(DateFormat('MMM').format(letter.created).toUpperCase(), style: const TextStyle(fontSize: 12, letterSpacing: 1)),
                      Text(DateFormat('HH:mm').format(letter.created), style: const TextStyle(fontSize: 10, color: Colors.brown)),
                    ],
                  ),
                ),
                const Spacer(),
                // 邮戳不同
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle, 
                    border: Border.all(color: isFromHim ? accentColor : Colors.brown.withOpacity(0.3), width: 2)
                  ),
                  child: Text(isFromHim ? 'FROM HIM' : 'LETTER', style: TextStyle(fontSize: 8, color: isFromHim ? accentColor : Colors.brown)),
                ),
              ],
            ),
            const Divider(color: Color(0xFFE8DCC8), height: 30),
            Text(
              isFromHim ? '风带来了一封他的信，轻点查收。' : (letter.content.isEmpty ? '（只放了一张照片）' : letter.content), 
              maxLines: 3, 
              overflow: TextOverflow.ellipsis, 
              style: TextStyle(fontSize: 15, height: 1.6, fontStyle: isFromHim ? FontStyle.italic : FontStyle.normal)
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (isFromHim)
                  Text(letter.isOpened ? '再读一遍 →' : '拆开他的信 →', style: const TextStyle(color: accentColor, fontWeight: FontWeight.bold))
                else if (letter.isReady && !letter.isOpened) 
                  const Text('有回信了 →', style: TextStyle(color: Colors.brown, fontWeight: FontWeight.bold))
                else if (!letter.isReady) 
                  const Text('等待回信中...', style: TextStyle(color: Colors.brown, fontSize: 12))
                else 
                  const Text('再读一遍 →', style: TextStyle(color: Colors.brown, fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ================= 信件详情页 =================
class LetterDetailPage extends StatefulWidget {
  final Letter letter;
  const LetterDetailPage({super.key, required this.letter});
  @override
  State<LetterDetailPage> createState() => _LetterDetailPageState();
}

class _LetterDetailPageState extends State<LetterDetailPage> {
  late bool _opened;

  @override
  void initState() {
    super.initState();
    _opened = widget.letter.isOpened;
  }

  bool get _canOpen => DateTime.now().millisecondsSinceEpoch >= widget.letter.replyDueAt;

  Future<void> _openLetter() async {
    if (_opened || !_canOpen) return;
    await DB.markOpened(widget.letter.id);
    if (mounted) setState(() => _opened = true);
  }

  @override
  Widget build(BuildContext context) {
    final isFromHim = widget.letter.isFromHim;

    return Scaffold(
      appBar: AppBar(title: Text(isFromHim ? '他的来信' : '信件详情')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!isFromHim)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: paperColor, borderRadius: BorderRadius.circular(4),
                boxShadow: [BoxShadow(color: Colors.brown.withOpacity(0.08), blurRadius: 10, offset: const Offset(0, 5))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('yyyy年MM月dd日 HH:mm').format(widget.letter.created), style: const TextStyle(color: Colors.brown, fontSize: 12)),
                  const Divider(color: Color(0xFFE8DCC8), height: 30),
                  Text(widget.letter.content, style: const TextStyle(fontSize: 16, height: 1.8)),
                  if (widget.letter.imagePath != null) ...[
                    const SizedBox(height: 16),
                    ClipRRect(borderRadius: BorderRadius.circular(4), child: Image.file(File(widget.letter.imagePath!))),
                  ],
                ],
              ),
            ),
          
          if (!isFromHim) const SizedBox(height: 24),

          // 如果你写的信还没到时间，或者他的主动来信还没点开
          if (!_opened && _canOpen)
            _buildOpenEnvelope()
          else if (!_opened && !_canOpen)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('他在读信，风还没把回信吹来...', style: TextStyle(color: Colors.brown)))),
          
          // 展现回信 / 他的主动来信
          if (_opened || isFromHim)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(4),
                border: Border.all(color: accentColor.withOpacity(0.3)),
                boxShadow: [BoxShadow(color: Colors.brown.withOpacity(0.08), blurRadius: 10, offset: const Offset(0, 5))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [Icon(Icons.mail, color: accentColor, size: 16), const SizedBox(width: 8), Text(isFromHim ? '夏以昼 寄' : '他的回信', style: const TextStyle(fontWeight: FontWeight.bold, color: accentColor))]),
                  const Divider(height: 30),
                  Text(widget.letter.replyContent, style: const TextStyle(fontSize: 16, height: 1.8, fontStyle: FontStyle.italic)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOpenEnvelope() {
    return GestureDetector(
      onTap: _openLetter,
      child: Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(color: accentColor.withOpacity(0.2), borderRadius: BorderRadius.circular(12), border: Border.all(color: accentColor)),
        child: const Column(
          children: [
            Icon(Icons.mark_email_unread, size: 48, color: accentColor),
            SizedBox(height: 16),
            Text('有一封回信到了，轻点启封', style: TextStyle(color: accentColor, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }
}

// ================= 其他页面（手帐、字卡、设置） =================
// 这部分代码保持原样，直接复用之前的
class MemoScreen extends StatefulWidget {
  const MemoScreen({super.key});
  @override
  State<MemoScreen> createState() => _MemoScreenState();
}

class _MemoScreenState extends State<MemoScreen> {
  List<Memo> _memos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DB.getMemos();
    if (mounted) setState(() { _memos = list; _loading = false; });
  }

  Future<void> _addMemo() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ComposeMemoPage()));
    _load();
  }

  final List<Color> tagColors = [
    const Color(0xFFF8C8C8), const Color(0xFFC8E6C9), const Color(0xFFBBDEFB),
    const Color(0xFFFFE082), const Color(0xFFD1C4E9),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('手帐 · 碎碎念'), actions: [IconButton(onPressed: _addMemo, icon: const Icon(Icons.add))]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _memos.isEmpty
              ? const Center(child: Text('还没有记录哦，点右上角写一条吧。'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _memos.length,
                  itemBuilder: (context, index) {
                    final memo = _memos[index];
                    return _buildMemoRow(memo, tagColors[memo.colorIndex % tagColors.length]);
                  },
                ),
    );
  }

  Widget _buildMemoRow(Memo memo, Color tagColor) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 60,
            child: Column(
              children: [
                Text(DateFormat('dd').format(memo.created), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, height: 1.1)),
                Text(DateFormat('EEE').format(memo.created), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 4),
                Text(DateFormat('HH:mm').format(memo.created), style: const TextStyle(fontSize: 10, color: Colors.grey)),
              ],
            ),
          ),
          Column(
            children: [
              Container(width: 4, height: 20, decoration: BoxDecoration(color: tagColor, borderRadius: BorderRadius.circular(2))),
              Expanded(child: Container(width: 1, color: Colors.grey.shade300)),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 8, offset: const Offset(0, 2))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('yyyy.MM.dd').format(memo.created), style: const TextStyle(fontSize: 12, color: Colors.brown)),
                  const SizedBox(height: 8),
                  Text(memo.content, style: const TextStyle(fontSize: 15, height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CardBankPage extends StatefulWidget {
  const CardBankPage({super.key});
  @override
  State<CardBankPage> createState() => _CardBankPageState();
}

class _CardBankPageState extends State<CardBankPage> {
  List<WordCard> _cards = [];
  bool _loading = true;
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DB.getWordCards();
    if (mounted) setState(() { _cards = list; _loading = false; });
  }

  void _showBatchAddDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('批量添加字卡'),
        content: TextField(
          controller: controller, maxLines: 8,
          decoration: const InputDecoration(hintText: '支持一次粘贴多行，每行会变成一条独立字卡。', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              final lines = text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
              for (var line in lines) {
                await DB.insertWordCard(WordCard(id: Uuid().v4(), content: line));
              }
              if (mounted) { Navigator.pop(context); _load(); }
            },
            child: const Text('批量导入'),
          ),
        ],
      ),
    );
  }

  void _showEditDialog(WordCard card) {
    final controller = TextEditingController(text: card.content);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('编辑字卡'),
        content: TextField(controller: controller, maxLines: 3, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final newText = controller.text.trim();
              if (newText.isNotEmpty) {
                await DB.updateWordCard(WordCard(id: card.id, content: newText));
                if (mounted) { Navigator.pop(context); _load(); }
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除选中的 ${_selectedIds.length} 条字卡吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (confirm == true) {
      await DB.deleteWordCards(_selectedIds.toList());
      setState(() { _isSelectionMode = false; _selectedIds.clear(); });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isSelectionMode ? '已选 ${_selectedIds.length} 项' : '我的专属字卡库'),
        leading: _isSelectionMode
            ? IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() { _isSelectionMode = false; _selectedIds.clear(); }))
            : null,
        actions: [
          if (_isSelectionMode) ...[
            IconButton(icon: const Icon(Icons.select_all), onPressed: () {
              setState(() {
                if (_selectedIds.length == _cards.length) _selectedIds.clear();
                else _selectedIds.addAll(_cards.map((e) => e.id));
              });
            }),
            IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: _deleteSelected),
          ] else ...[
            IconButton(icon: const Icon(Icons.playlist_add), onPressed: _showBatchAddDialog),
          ]
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(hintText: '输入单条字卡...', border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
                    onSubmitted: (value) async {
                      if (value.trim().isNotEmpty) {
                        await DB.insertWordCard(WordCard(id: Uuid().v4(), content: value.trim()));
                        FocusScope.of(context).requestFocus(FocusNode());
                        _load();
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('输入后直接按回车键添加即可'))), child: const Text('添加')),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _cards.isEmpty
                    ? const Center(child: Text('还没有字卡，写几条试试吧～'))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _cards.length,
                        itemBuilder: (context, index) {
                          final card = _cards[index];
                          final isSelected = _selectedIds.contains(card.id);
                          return Card(
                            color: isSelected ? accentColor.withOpacity(0.2) : paperColor,
                            elevation: 0, margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: _isSelectionMode ? Checkbox(value: isSelected, onChanged: (val) => setState(() { if (val == true) _selectedIds.add(card.id); else _selectedIds.remove(card.id); })) : null,
                              title: Text(card.content),
                              onLongPress: () { if (!_isSelectionMode) setState(() { _isSelectionMode = true; _selectedIds.add(card.id); }); },
                              onTap: () {
                                if (_isSelectionMode) setState(() { if (isSelected) _selectedIds.remove(card.id); else _selectedIds.add(card.id); });
                                else _showEditDialog(card);
                              },
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class ComposeMemoPage extends StatefulWidget {
  const ComposeMemoPage({super.key});
  @override
  State<ComposeMemoPage> createState() => _ComposeMemoPageState();
}

class _ComposeMemoPageState extends State<ComposeMemoPage> {
  final TextEditingController _text = TextEditingController();
  int _selectedColor = 0;
  final List<Color> colors = [
    const Color(0xFFF8C8C8), const Color(0xFFC8E6C9), const Color(0xFFBBDEFB),
    const Color(0xFFFFE082), const Color(0xFFD1C4E9),
  ];

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) return;
    await DB.insertMemo(Memo(id: Uuid().v4(), content: _text.text.trim(), createdAt: DateTime.now().millisecondsSinceEpoch, colorIndex: _selectedColor));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('新记录')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(controller: _text, maxLines: 8, decoration: const InputDecoration(hintText: '记下此刻的心情...', border: OutlineInputBorder())),
            const SizedBox(height: 16),
            Row(
              children: [
                const Text('标签颜色: '),
                ...List.generate(colors.length, (index) {
                  return GestureDetector(
                    onTap: () => setState(() => _selectedColor = index),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: 30, height: 30,
                      decoration: BoxDecoration(color: colors[index], shape: BoxShape.circle, border: _selectedColor == index ? Border.all(color: Colors.black, width: 2) : null),
                    ),
                  );
                }),
              ],
            ),
            const Spacer(),
            SizedBox(width: double.infinity, height: 50, child: FilledButton(onPressed: _save, child: const Text('保存记录'))),
          ],
        ),
      ),
    );
  }
}

class ComposeLetterPage extends StatefulWidget {
  const ComposeLetterPage({super.key});
  @override
  State<ComposeLetterPage> createState() => _ComposeLetterPageState();
}

class _ComposeLetterPageState extends State<ComposeLetterPage> {
  final TextEditingController _text = TextEditingController();
  String? _imagePath;
  bool _sending = false;

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final lettersDir = Directory('${dir.path}/letters');
    await lettersDir.create(recursive: true);
    final targetPath = '${lettersDir.path}/${Uuid().v4()}.jpg';
    await File(picked.path).copy(targetPath);
    if (mounted) setState(() => _imagePath = targetPath);
  }

  Future<void> _send() async {
    if (_text.text.trim().isEmpty && _imagePath == null) return;
    setState(() => _sending = true);
    try {
      final minString = await DB.getSetting('minMinutes', '360');
      final maxString = await DB.getSetting('maxMinutes', '1440');
      var minMinutes = int.tryParse(minString) ?? 360;
      var maxMinutes = int.tryParse(maxString) ?? 1440;
      final dueMinutes = minMinutes + Random().nextInt(maxMinutes - minMinutes + 1);
      final now = DateTime.now();

      final letter = Letter(
        id: Uuid().v4(), content: _text.text.trim(), imagePath: _imagePath,
        createdAt: now.millisecondsSinceEpoch,
        replyDueAt: now.add(Duration(minutes: dueMinutes)).millisecondsSinceEpoch,
        replyContent: await generateReply(),
        opened: 0, isFromPartner: 0,
      );

      await DB.insertLetter(letter);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('写信')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: paperColor, borderRadius: BorderRadius.circular(4)),
              child: TextField(
                controller: _text, maxLines: 10,
                style: const TextStyle(fontSize: 16, height: 1.8, fontFamily: 'serif'),
                decoration: const InputDecoration(hintText: '写给高维的你...', border: InputBorder.none),
              ),
            ),
            const SizedBox(height: 16),
            if (_imagePath != null)
              Stack(
                children: [
                  Image.file(File(_imagePath!), height: 150, fit: BoxFit.cover),
                  Positioned(right: 0, top: 0, child: IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => setState(() => _imagePath = null))),
                ],
              ),
            Row(
              children: [
                OutlinedButton.icon(onPressed: _pickImage, icon: const Icon(Icons.photo), label: const Text('照片')),
                const Spacer(),
                FilledButton.icon(onPressed: _sending ? null : _send, icon: const Icon(Icons.send), label: Text(_sending ? '投递中' : '投递')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _minController = TextEditingController();
  final _maxController = TextEditingController();
  final _partnerNameController = TextEditingController(); 

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _minController.text = await DB.getSetting('minMinutes', '360');
    _maxController.text = await DB.getSetting('maxMinutes', '1440');
    _partnerNameController.text = await DB.getSetting('partnerName', '高维的你');
  }

  Future<void> _save() async {
    final min = int.tryParse(_minController.text) ?? 360;
    final max = int.tryParse(_maxController.text) ?? 1440;
    final partnerName = _partnerNameController.text.trim();
    
    await DB.setSetting('minMinutes', min.toString());
    await DB.setSetting('maxMinutes', max.toString());
    await DB.setSetting('partnerName', partnerName.isEmpty ? '高维的你' : partnerName);

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: const Icon(Icons.style_outlined, color: accentColor),
              title: const Text('我的专属字卡库'), subtitle: const Text('添加、编辑、批量管理回信字卡'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CardBankPage())),
            ),
          ),
          const SizedBox(height: 20),
          const Text('✉️ 对方的专属称呼', style: TextStyle(fontWeight: FontWeight.bold, color: inkColor)),
          const SizedBox(height: 10),
          TextField(
            controller: _partnerNameController,
            decoration: const InputDecoration(labelText: '信头和落款显示的名字', hintText: '例如：夏以昼', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 20),
          const Text('⏱ 回信时间设置（单位：分钟）', style: TextStyle(fontWeight: FontWeight.bold, color: inkColor)),
          const SizedBox(height: 10),
          TextField(controller: _minController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '最少等待时间', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          TextField(controller: _maxController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '最多等待时间', border: OutlineInputBorder())),
          const SizedBox(height: 24),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: _save, child: const Text('保存所有设置'))),
        ],
      ),
    );
  }
}