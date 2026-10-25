import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // 新增：剪贴板
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:share_plus/share_plus.dart';
import 'package:archive/archive_io.dart';

// ================= 主题颜色管理 =================
final ValueNotifier<int> themeNotifier = ValueNotifier<int>(0);
final ValueNotifier<double> fontScaleNotifier = ValueNotifier<double>(1.0);

const List<Map<String, dynamic>> appThemes = [
  {
    'name': '复古羊皮纸',
    'bg': Color(0xFFFDF8F0),
    'paper': Color(0xFFF9EBC8),
    'ink': Color(0xFF3A2D28),
    'accent': Color(0xFFD8A48F),
    'isDark': false,
  },
  {
    'name': '樱花季',
    'bg': Color(0xFFFFF0F5),
    'paper': Color(0xFFFFE4E1),
    'ink': Color(0xFF4A3B42),
    'accent': Color(0xFFF48FB1),
    'isDark': false,
  },
  {
    'name': '深海夜',
    'bg': Color(0xFF121212),
    'paper': Color(0xFF1E1E1E),
    'ink': Color(0xFFE0E0E0),
    'accent': Color(0xFFCE93D8),
    'isDark': true,
  },
  {
    'name': '雾霾蓝',
    'bg': Color(0xFFF0F4F8),
    'paper': Color(0xFFE1E8ED),
    'ink': Color(0xFF2C3E50),
    'accent': Color(0xFF81C784),
    'isDark': false,
  },
];

Color get appBg => appThemes[themeNotifier.value]['bg'];
Color get paperColor => appThemes[themeNotifier.value]['paper'];
Color get inkColor => appThemes[themeNotifier.value]['ink'];
Color get accentColor => appThemes[themeNotifier.value]['accent'];
bool get isDarkMode => appThemes[themeNotifier.value]['isDark'];

// --- 数据模型 ---
class Letter {
  final String id;
  final String content;
  final String? imagePath;
  final int createdAt;
  final int replyDueAt;
  final String replyContent;
  final int opened;
  final int isFromPartner;
  final int isArchived;

  const Letter({
    required this.id, required this.content, required this.imagePath,
    required this.createdAt, required this.replyDueAt,
    required this.replyContent, required this.opened, required this.isFromPartner,
    required this.isArchived,
  });

  bool get isOpened => opened == 1;
  bool get isFromHim => isFromPartner == 1;
  bool get isReady => isFromHim || DateTime.now().millisecondsSinceEpoch >= replyDueAt;
  DateTime get created => DateTime.fromMillisecondsSinceEpoch(createdAt);
  DateTime get due => DateTime.fromMillisecondsSinceEpoch(replyDueAt);

  Map<String, Object?> toMap() => {
        'id': id, 'content': content, 'imagePath': imagePath,
        'createdAt': createdAt, 'replyDueAt': replyDueAt,
        'replyContent': replyContent, 'opened': opened, 
        'isFromPartner': isFromPartner, 'isArchived': isArchived,
      };

  factory Letter.fromMap(Map<String, Object?> map) => Letter(
        id: map['id'] as String, content: map['content'] as String,
        imagePath: map['imagePath'] as String?, createdAt: map['createdAt'] as int,
        replyDueAt: map['replyDueAt'] as int, replyContent: map['replyContent'] as String,
        opened: map['opened'] as int, isFromPartner: map['isFromPartner'] as int? ?? 0,
        isArchived: map['isArchived'] as int? ?? 0,
      );
}

class Memo {
  final String id;
  final String content;
  final int createdAt;
  final int colorIndex;
  final int isArchived;
  final String? imagePath;

  const Memo({
    required this.id, required this.content,
    required this.createdAt, required this.colorIndex, required this.isArchived,
    this.imagePath,
  });

  DateTime get created => DateTime.fromMillisecondsSinceEpoch(createdAt);

  Map<String, Object?> toMap() => {
        'id': id, 'content': content,
        'createdAt': createdAt, 'colorIndex': colorIndex, 
        'isArchived': isArchived, 'imagePath': imagePath,
      };

  factory Memo.fromMap(Map<String, Object?> map) => Memo(
        id: map['id'] as String, content: map['content'] as String,
        createdAt: map['createdAt'] as int, colorIndex: map['colorIndex'] as int,
        isArchived: map['isArchived'] as int? ?? 0,
        imagePath: map['imagePath'] as String?,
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
      path, version: 7, 
      onCreate: (db, version) async => await _createTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await db.execute('CREATE TABLE memos(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL, colorIndex INTEGER NOT NULL)');
        if (oldVersion < 3) await db.execute('CREATE TABLE word_cards(id TEXT PRIMARY KEY, content TEXT NOT NULL)');
        if (oldVersion < 4) await db.execute('ALTER TABLE letters ADD COLUMN isFromPartner INTEGER NOT NULL DEFAULT 0');
        if (oldVersion < 5) {
          await db.execute('ALTER TABLE letters ADD COLUMN isArchived INTEGER NOT NULL DEFAULT 0');
          await db.execute('ALTER TABLE memos ADD COLUMN isArchived INTEGER NOT NULL DEFAULT 0');
        }
        if (oldVersion < 6) {
          await db.execute('CREATE TABLE crane_history(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL)');
        }
        if (oldVersion < 7) {
          await db.execute('ALTER TABLE memos ADD COLUMN imagePath TEXT');
        }
      },
    );
    return _db!;
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('CREATE TABLE letters(id TEXT PRIMARY KEY, content TEXT NOT NULL, imagePath TEXT, createdAt INTEGER NOT NULL, replyDueAt INTEGER NOT NULL, replyContent TEXT NOT NULL, opened INTEGER NOT NULL, isFromPartner INTEGER NOT NULL DEFAULT 0, isArchived INTEGER NOT NULL DEFAULT 0)');
    await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    await db.execute('CREATE TABLE memos(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL, colorIndex INTEGER NOT NULL, isArchived INTEGER NOT NULL DEFAULT 0, imagePath TEXT)');
    await db.execute('CREATE TABLE word_cards(id TEXT PRIMARY KEY, content TEXT NOT NULL)');
    await db.execute('CREATE TABLE crane_history(id TEXT PRIMARY KEY, content TEXT NOT NULL, createdAt INTEGER NOT NULL)');
  }

  static Future<void> insertLetter(Letter letter) async => (await db).insert('letters', letter.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<List<Letter>> getLetters() async => (await (await db).query('letters', where: 'isArchived = 0', orderBy: 'createdAt DESC')).map(Letter.fromMap).toList();
  static Future<List<Letter>> getArchivedLetters() async => (await (await db).query('letters', where: 'isArchived = 1', orderBy: 'createdAt DESC')).map(Letter.fromMap).toList();
  static Future<void> markOpened(String id) async => (await db).update('letters', {'opened': 1}, where: 'id = ?', whereArgs: [id]);
  static Future<void> archiveLetter(String id, bool archive) async => (await db).update('letters', {'isArchived': archive ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  
  static Future<void> deleteLetter(Letter letter) async {
    if (letter.imagePath != null) {
      final file = File(letter.imagePath!);
      if (await file.exists()) await file.delete(); 
    }
    await (await db).delete('letters', where: 'id = ?', whereArgs: [letter.id]);
  }

  static Future<void> insertMemo(Memo memo) async => (await db).insert('memos', memo.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<void> updateMemo(Memo memo) async => (await db).update('memos', memo.toMap(), where: 'id = ?', whereArgs: [memo.id]);
  static Future<void> deleteMemo(String id) async => (await db).delete('memos', where: 'id = ?', whereArgs: [id]);
  static Future<void> archiveMemo(String id, bool archive) async => (await db).update('memos', {'isArchived': archive ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  
  static Future<List<Memo>> getMemos() async => (await (await db).query('memos', where: 'isArchived = 0', orderBy: 'createdAt DESC')).map(Memo.fromMap).toList();
  static Future<List<Memo>> getArchivedMemos() async => (await (await db).query('memos', where: 'isArchived = 1', orderBy: 'createdAt DESC')).map(Memo.fromMap).toList();

  static Future<void> insertWordCard(WordCard card) async => (await db).insert('word_cards', card.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<void> updateWordCard(WordCard card) async => (await db).update('word_cards', card.toMap(), where: 'id = ?', whereArgs: [card.id]);
  static Future<List<WordCard>> getWordCards() async => (await (await db).query('word_cards')).map(WordCard.fromMap).toList();
  static Future<void> deleteWordCard(String id) async => (await db).delete('word_cards', where: 'id = ?', whereArgs: [id]);
  static Future<void> deleteWordCards(List<String> ids) async {
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(',');
    await (await db).delete('word_cards', where: 'id IN ($placeholders)', whereArgs: ids);
  }

  static Future<void> insertCraneRecord(String content) async {
    await (await db).insert('crane_history', {
      'id': Uuid().v4(), 'content': content,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
  }
  static Future<List<Map<String, dynamic>>> getCraneRecords() async {
    return await (await db).query('crane_history', orderBy: 'createdAt DESC');
  }

  static Future<String> getSetting(String key, String fallback) async {
    final rows = await (await db).query('settings', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? fallback : rows.first['value'] as String;
  }
  static Future<void> setSetting(String key, String value) async => (await db).insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
}

// --- 回信生成器 ---
Future<String> generateReply() async {
  final customCards = await DB.getWordCards();
  if (customCards.isEmpty) {
    return '致 我亲爱的：\n\n我的字卡库还是空的，去设置里给我写几句话吧，不然我不知道该说什么啦。\n\n——来自你的专属陪伴';
  }

  final sourceList = customCards.map((e) => e.content).toList();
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

Future<Letter> generateIncomingLetter() async {
  final reply = await generateReply();
  final now = DateTime.now();
  return Letter(
    id: Uuid().v4(), content: '风带来了一封他的信。', imagePath: null,
    createdAt: now.millisecondsSinceEpoch, replyDueAt: now.millisecondsSinceEpoch,
    replyContent: reply, opened: 0, isFromPartner: 1, isArchived: 0,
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
    return ValueListenableBuilder<int>(
      valueListenable: themeNotifier,
      builder: (context, themeIndex, child) {
        return ValueListenableBuilder<double>(
          valueListenable: fontScaleNotifier,
          builder: (context, scale, child) {
            return MaterialApp(
              title: '风の手帐信箱',
              debugShowCheckedModeBanner: false,
              builder: (context, child) {
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                );
              },
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: ColorScheme.fromSeed(
                  seedColor: accentColor,
                  brightness: isDarkMode ? Brightness.dark : Brightness.light,
                ),
                scaffoldBackgroundColor: appBg,
                appBarTheme: AppBarTheme(
                  backgroundColor: Colors.transparent, elevation: 0, centerTitle: true, 
                  foregroundColor: inkColor, iconTheme: IconThemeData(color: inkColor),
                ),
                textTheme: TextTheme(
                  bodyLarge: TextStyle(fontFamily: 'serif', color: inkColor),
                  bodyMedium: TextStyle(fontFamily: 'serif', color: inkColor),
                  titleLarge: TextStyle(fontFamily: 'serif', color: inkColor, fontWeight: FontWeight.bold),
                ),
              ),
              home: const AuthGate(),
            );
          }
        );
      },
    );
  }
}

// ================= 安全验证大门 =================
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _isLoading = true;
  bool _hasPassword = false;
  bool _isUnlocked = false;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    final themeIndexStr = await DB.getSetting('themeIndex', '0');
    themeNotifier.value = int.tryParse(themeIndexStr) ?? 0;

    final pwd = await DB.getSetting('appPassword', '');
    if (mounted) {
      setState(() {
        _hasPassword = pwd.isNotEmpty;
        _isLoading = false;
        _isUnlocked = !_hasPassword;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return Scaffold(body: Center(child: CircularProgressIndicator(color: accentColor)));
    if (_isUnlocked) return const MainNavigation();
    return PasswordScreen(
      isSettingUp: !_hasPassword,
      onSuccess: () => setState(() => _isUnlocked = true),
    );
  }
}

// ================= 密码界面 =================
class PasswordScreen extends StatefulWidget {
  final bool isSettingUp;
  final VoidCallback onSuccess;
  const PasswordScreen({super.key, required this.isSettingUp, required this.onSuccess});
  @override
  State<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends State<PasswordScreen> {
  final TextEditingController _pwdController = TextEditingController();
  String _errorText = '';
  bool _isConfirming = false;
  String _firstPassword = '';

  Future<void> _submit() async {
    final input = _pwdController.text.trim();
    if (input.length < 4) {
      setState(() => _errorText = '密码至少需要 4 位数字');
      return;
    }

    if (widget.isSettingUp) {
      if (!_isConfirming) {
        setState(() {
          _firstPassword = input;
          _isConfirming = true;
          _errorText = '';
          _pwdController.clear();
        });
      } else {
        if (input == _firstPassword) {
          await DB.setSetting('appPassword', input);
          widget.onSuccess();
        } else {
          setState(() {
            _errorText = '两次密码不一致，请重新设置';
            _isConfirming = false;
            _firstPassword = '';
            _pwdController.clear();
          });
        }
      }
    } else {
      final savedPwd = await DB.getSetting('appPassword', '');
      if (input == savedPwd) {
        widget.onSuccess();
      } else {
        setState(() {
          _errorText = '密码不对哦，再想想？';
          _pwdController.clear();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String title = widget.isSettingUp ? (_isConfirming ? '再输入一次' : '设置安全密码') : '欢迎回来';
    String subtitle = widget.isSettingUp ? '给你的秘密花园加把锁吧' : '请输入密码打开信箱';

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline, size: 72, color: accentColor),
              const SizedBox(height: 24),
              Text(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: inkColor, letterSpacing: 2)),
              const SizedBox(height: 8),
              Text(subtitle, style: const TextStyle(fontSize: 14, color: Colors.grey)),
              const SizedBox(height: 32),
              TextField(
                controller: _pwdController, keyboardType: TextInputType.number, obscureText: true,
                textAlign: TextAlign.center, maxLength: 6,
                style: TextStyle(fontSize: 24, letterSpacing: 12, fontWeight: FontWeight.bold, color: inkColor),
                decoration: InputDecoration(
                  counterText: '', hintText: '••••',
                  errorText: _errorText.isEmpty ? null : _errorText,
                  errorStyle: const TextStyle(letterSpacing: 0),
                  border: const OutlineInputBorder(), filled: true, fillColor: paperColor,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity, height: 50,
                child: FilledButton(onPressed: _submit, child: Text(widget.isSettingUp ? '确认' : '解锁')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================= 底部导航 =================
class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});
  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;
  final List<Widget> _pages = [const MailboxScreen(), const CraneScreen(), const MemoScreen()];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _pages[_currentIndex],
      bottomNavigationBar: NavigationBar(
        backgroundColor: paperColor.withOpacity(0.95),
        indicatorColor: accentColor.withOpacity(0.3),
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) => setState(() => _currentIndex = index),
        destinations: [
          NavigationDestination(icon: Icon(Icons.mail_outline, color: inkColor), label: '信箱'),
          NavigationDestination(icon: Icon(Icons.auto_awesome, color: inkColor), label: '纸鹤'),
          NavigationDestination(icon: Icon(Icons.book_outlined, color: inkColor), label: '手帐'),
        ],
      ),
    );
  }
}

// ================= 纸鹤页面 =================
class CraneScreen extends StatefulWidget {
  const CraneScreen({super.key});
  @override
  State<CraneScreen> createState() => _CraneScreenState();
}

class _CraneScreenState extends State<CraneScreen> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _slideAnimation;
  late Animation<double> _fadeAnimation;

  bool _isLoading = true;
  bool _hasDrawnToday = false;
  String _todayCardContent = '';

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
    _slideAnimation = Tween<double>(begin: 50, end: 0).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(CurvedAnimation(parent: _controller, curve: const Interval(0.2, 0.8, curve: Curves.easeIn)));
    _checkStatus();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _checkStatus() async {
    final lastDrawDate = await DB.getSetting('lastDrawDate', '');
    final todayDate = DateFormat('yyyy-MM-dd').format(DateTime.now());
    
    if (lastDrawDate == todayDate) {
      final content = await DB.getSetting('todayCardContent', '');
      setState(() {
        _hasDrawnToday = true;
        _todayCardContent = content;
        _isLoading = false;
      });
      _controller.forward();
    } else {
      setState(() {
        _hasDrawnToday = false;
        _isLoading = false;
      });
    }
  }

  Future<void> _drawCard() async {
    if (_hasDrawnToday) return;

    final customCards = await DB.getWordCards();
    if (customCards.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('字卡库空空的，先去设置里写几张字卡吧~')));
      }
      return;
    }

    final sourceList = customCards.map((e) => e.content).toList();
    final rnd = Random();
    final pickedCard = sourceList[rnd.nextInt(sourceList.length)];

    final todayDate = DateFormat('yyyy-MM-dd').format(DateTime.now());

    await DB.setSetting('lastDrawDate', todayDate);
    await DB.setSetting('todayCardContent', pickedCard);
    await DB.insertCraneRecord(pickedCard);

    setState(() {
      _hasDrawnToday = true;
      _todayCardContent = pickedCard;
    });

    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('纸鹤 · 每日一签', style: TextStyle(color: inkColor)),
        actions: [
          IconButton(
            icon: Icon(Icons.history, color: inkColor),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CraneHistoryPage())),
          ),
        ],
      ),
      body: _isLoading 
        ? const Center(child: CircularProgressIndicator())
        : Center(
            child: Padding(
              padding: const EdgeInsets.all(32.0),
              child: _hasDrawnToday ? _buildOpenedCard() : _buildClosedEnvelope(),
            ),
          ),
    );
  }

  Widget _buildClosedEnvelope() {
    return GestureDetector(
      onTap: _drawCard,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 200, height: 140,
            decoration: BoxDecoration(
              color: paperColor, borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accentColor.withOpacity(0.5), width: 2),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.3 : 0.1), blurRadius: 20, offset: const Offset(0, 10))],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: 0,
                  child: ClipPath(
                    clipper: TriangleClipper(),
                    child: Container(width: 196, height: 70, color: accentColor.withOpacity(0.2)),
                  ),
                ),
                Icon(Icons.auto_awesome, size: 48, color: accentColor),
              ],
            ),
          ),
          const SizedBox(height: 40),
          Text('轻点拆开今日纸鹤', style: TextStyle(fontSize: 18, color: inkColor, fontWeight: FontWeight.bold, letterSpacing: 2)),
          const SizedBox(height: 10),
          const Text('每天只能抽取一次哦', style: TextStyle(fontSize: 12, color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildOpenedCard() {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _slideAnimation.value),
          child: Opacity(opacity: _fadeAnimation.value, child: child),
        );
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        decoration: BoxDecoration(
          color: paperColor, borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accentColor.withOpacity(0.3)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.3 : 0.08), blurRadius: 15, offset: const Offset(0, 8))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.format_quote, size: 40, color: accentColor.withOpacity(0.5)),
            const SizedBox(height: 20),
            Text(
              _todayCardContent, textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, height: 1.6, fontFamily: 'serif', color: inkColor, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 40),
            Divider(color: inkColor.withOpacity(0.2)),
            const SizedBox(height: 10),
            const Text('今日已抽取，明天再来吧', style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}

class TriangleClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final path = Path();
    path.moveTo(0, 0);
    path.lineTo(size.width, 0);
    path.lineTo(size.width / 2, size.height);
    path.close();
    return path;
  }
  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

// ================= 纸鹤历史页面 =================
class CraneHistoryPage extends StatefulWidget {
  const CraneHistoryPage({super.key});
  @override
  State<CraneHistoryPage> createState() => _CraneHistoryPageState();
}

class _CraneHistoryPageState extends State<CraneHistoryPage> {
  List<Map<String, dynamic>> _history = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await DB.getCraneRecords();
    if (mounted) setState(() { _history = data; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('纸鹤收藏册', style: TextStyle(color: inkColor))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _history.isEmpty
              ? Center(child: Text('还没有抽过纸鹤哦', style: TextStyle(color: inkColor)))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _history.length,
                  itemBuilder: (context, index) {
                    final item = _history[index];
                    final date = DateTime.fromMillisecondsSinceEpoch(item['createdAt']);
                    return Card(
                      color: paperColor, margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        title: Text(item['content'], style: TextStyle(color: inkColor, fontSize: 16)),
                        subtitle: Text(DateFormat('yyyy.MM.dd HH:mm').format(date), style: const TextStyle(color: Colors.grey)),
                      ),
                    );
                  },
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
    _checkAndGenerateIncoming();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _checkAndGenerateIncoming() async {
    final lastIncomingStr = await DB.getSetting('lastIncomingDate', '0');
    final lastDate = int.tryParse(lastIncomingStr) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    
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

  Future<void> _openArchive() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ArchivedLettersPage()));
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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Letters', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, letterSpacing: 2, color: inkColor)),
                        const Text('信件 · 慢一点的话', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: _openArchive, icon: Icon(Icons.inventory_2_outlined, color: inkColor)),
                  IconButton(onPressed: _compose, icon: Icon(Icons.edit_outlined, color: inkColor)),
                  IconButton(onPressed: _openSettings, icon: Icon(Icons.settings_outlined, color: inkColor)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _letters.isEmpty
                      ? Center(child: Text('信箱空空的，写一封吧。', style: TextStyle(color: inkColor)))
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
          color: isFromHim ? accentColor.withOpacity(0.1) : paperColor,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: isFromHim ? accentColor.withOpacity(0.5) : inkColor.withOpacity(0.1)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.2 : 0.05), blurRadius: 10, offset: const Offset(0, 5))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(DateFormat('dd').format(letter.created), style: TextStyle(fontSize: 36, fontWeight: FontWeight.w300, height: 0.9, color: inkColor)),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(DateFormat('MMM').format(letter.created).toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: 1, color: inkColor)),
                      Text(DateFormat('HH:mm').format(letter.created), style: const TextStyle(fontSize: 10, color: Colors.grey)),
                    ],
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle, 
                    border: Border.all(color: isFromHim ? accentColor : inkColor.withOpacity(0.3), width: 2)
                  ),
                  child: Text(isFromHim ? 'FROM HIM' : 'LETTER', style: TextStyle(fontSize: 8, color: isFromHim ? accentColor : inkColor)),
                ),
              ],
            ),
            Divider(color: inkColor.withOpacity(0.2), height: 30),
            Text(
              isFromHim ? '风带来了一封他的信，轻点查收。' : (letter.content.isEmpty ? '（只放了一张照片）' : letter.content), 
              maxLines: 3, overflow: TextOverflow.ellipsis, 
              style: TextStyle(fontSize: 15, height: 1.6, color: inkColor, fontStyle: isFromHim ? FontStyle.italic : FontStyle.normal)
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (isFromHim)
                  Text(letter.isOpened ? '再读一遍 →' : '拆开他的信 →', style: TextStyle(color: accentColor, fontWeight: FontWeight.bold))
                else if (letter.isReady && !letter.isOpened) 
                  Text('有回信了 →', style: TextStyle(color: inkColor, fontWeight: FontWeight.bold))
                else if (!letter.isReady) 
                  const Text('等待回信中...', style: TextStyle(color: Colors.grey, fontSize: 12))
                else 
                  Text('再读一遍 →', style: TextStyle(color: inkColor, fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ================= 归档信箱页面 =================
class ArchivedLettersPage extends StatefulWidget {
  const ArchivedLettersPage({super.key});
  @override
  State<ArchivedLettersPage> createState() => _ArchivedLettersPageState();
}

class _ArchivedLettersPageState extends State<ArchivedLettersPage> {
  List<Letter> _letters = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DB.getArchivedLetters();
    if (mounted) setState(() { _letters = list; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('信件归档箱', style: TextStyle(color: inkColor))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _letters.isEmpty
              ? Center(child: Text('这里空空的，没有归档的信件。', style: TextStyle(color: inkColor)))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                  itemCount: _letters.length,
                  itemBuilder: (context, index) {
                    final letter = _letters[index];
                    return Card(
                      color: paperColor,
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: Icon(Icons.mail_outline, color: inkColor),
                        title: Text(
                          letter.isFromHim ? '来自他的信' : (letter.content.isEmpty ? '一张照片' : letter.content),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: inkColor)
                        ),
                        subtitle: Text(DateFormat('yyyy.MM.dd HH:mm').format(letter.created), style: const TextStyle(color: Colors.grey)),
                        trailing: IconButton(
                          icon: Icon(Icons.unarchive, color: accentColor),
                          tooltip: '恢复',
                          onPressed: () async {
                            await DB.archiveLetter(letter.id, false); 
                            _load();
                          },
                        ),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LetterDetailPage(letter: letter))).then((_) => _load()),
                      ),
                    );
                  },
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
  late bool _isArchived;

  @override
  void initState() {
    super.initState();
    _opened = widget.letter.isOpened;
    _isArchived = widget.letter.isArchived == 1;
  }

  bool get _canOpen => DateTime.now().millisecondsSinceEpoch >= widget.letter.replyDueAt;

  Future<void> _openLetter() async {
    if (_opened || !_canOpen) return;
    await DB.markOpened(widget.letter.id);
    if (mounted) setState(() => _opened = true);
  }

  Future<void> _toggleArchive() async {
    await DB.archiveLetter(widget.letter.id, !_isArchived);
    if (mounted) {
      setState(() => _isArchived = !_isArchived);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isArchived ? '信件已归档' : '信件已恢复到信箱')),
      );
      if (_isArchived) Navigator.pop(context); 
    }
  }

  Future<void> _deleteLetter() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: paperColor,
        title: Text('彻底删除', style: TextStyle(color: inkColor)),
        content: Text('这封信（及相关照片）将被彻底抹除，无法恢复。确定吗？', style: TextStyle(color: inkColor)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true), 
            child: const Text('删除')
          ),
        ],
      ),
    );
    if (confirm == true) {
      await DB.deleteLetter(widget.letter);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFromHim = widget.letter.isFromHim;
    return Scaffold(
      appBar: AppBar(
        title: Text(isFromHim ? '他的来信' : '信件详情', style: TextStyle(color: inkColor)),
        actions: [
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: inkColor),
            onSelected: (val) {
              if (val == 'archive') _toggleArchive();
              if (val == 'delete') _deleteLetter();
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'archive',
                child: Row(
                  children: [
                    Icon(_isArchived ? Icons.unarchive : Icons.archive, color: inkColor, size: 20),
                    const SizedBox(width: 8),
                    Text(_isArchived ? '恢复到信箱' : '归档信件', style: TextStyle(color: inkColor)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(Icons.delete_forever, color: Colors.red, size: 20),
                    SizedBox(width: 8),
                    Text('彻底删除', style: TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ],
          )
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!isFromHim)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: paperColor, borderRadius: BorderRadius.circular(4),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.2 : 0.08), blurRadius: 10, offset: const Offset(0, 5))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('yyyy年MM月dd日 HH:mm').format(widget.letter.created), style: const TextStyle(color: Colors.grey, fontSize: 12)),
                  Divider(color: inkColor.withOpacity(0.2), height: 30),
                  Text(widget.letter.content, style: TextStyle(fontSize: 16, height: 1.8, color: inkColor)),
                  if (widget.letter.imagePath != null) ...[
                    const SizedBox(height: 16),
                    ClipRRect(borderRadius: BorderRadius.circular(4), child: Image.file(File(widget.letter.imagePath!))),
                  ],
                ],
              ),
            ),
          if (!isFromHim) const SizedBox(height: 24),
          if (!_opened && _canOpen)
            _buildOpenEnvelope()
          else if (!_opened && !_canOpen)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('他在读信，风还没把回信吹来...', style: TextStyle(color: Colors.grey)))),
          if (_opened || isFromHim)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: paperColor, borderRadius: BorderRadius.circular(4),
                border: Border.all(color: accentColor.withOpacity(0.5)),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.2 : 0.08), blurRadius: 10, offset: const Offset(0, 5))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [Icon(Icons.mail, color: accentColor, size: 16), const SizedBox(width: 8), Text(isFromHim ? '夏以昼 寄' : '他的回信', style: TextStyle(fontWeight: FontWeight.bold, color: accentColor))]),
                  Divider(color: inkColor.withOpacity(0.2), height: 30),
                  Text(widget.letter.replyContent, style: TextStyle(fontSize: 16, height: 1.8, fontStyle: FontStyle.italic, color: inkColor)),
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
        child: Column(
          children: [
            Icon(Icons.mark_email_unread, size: 48, color: accentColor),
            const SizedBox(height: 16),
            Text('有一封回信到了，轻点启封', style: TextStyle(color: accentColor, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }
}

// ================= 手帐页面 =================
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

  Future<void> _addOrEditMemo([Memo? memo]) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ComposeMemoPage(existingMemo: memo)));
    _load();
  }

  void _showMemoOptions(Memo memo) {
    showModalBottomSheet(
      context: context,
      backgroundColor: paperColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.edit, color: inkColor),
              title: Text('修改记录', style: TextStyle(color: inkColor)),
              onTap: () { Navigator.pop(context); _addOrEditMemo(memo); },
            ),
            ListTile(
              leading: Icon(Icons.archive_outlined, color: inkColor),
              title: Text('归档记录', style: TextStyle(color: inkColor)),
              onTap: () async {
                await DB.archiveMemo(memo.id, true);
                if (mounted) Navigator.pop(context);
                _load();
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('彻底删除', style: TextStyle(color: Colors.red)),
              onTap: () async {
                Navigator.pop(context);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    backgroundColor: paperColor,
                    title: Text('删除记录', style: TextStyle(color: inkColor)),
                    content: Text('确定要彻底丢进风里吗？', style: TextStyle(color: inkColor)),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        onPressed: () => Navigator.pop(context, true), 
                        child: const Text('删除')
                      ),
                    ],
                  ),
                );
                if (confirm == true) { await DB.deleteMemo(memo.id); _load(); }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openArchive() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ArchivedMemosPage()));
    _load();
  }

  final List<Color> tagColors = [
    const Color(0xFFF8C8C8), const Color(0xFFC8E6C9), const Color(0xFFBBDEFB),
    const Color(0xFFFFE082), const Color(0xFFD1C4E9),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('手帐 · 碎碎念', style: TextStyle(color: inkColor)), 
        actions: [
          IconButton(onPressed: _openArchive, icon: Icon(Icons.inventory_2_outlined, color: inkColor)),
          IconButton(onPressed: () => _addOrEditMemo(), icon: Icon(Icons.add, color: inkColor)),
        ]
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _memos.isEmpty
              ? Center(child: Text('还没有记录哦，点右上角写一条吧。', style: TextStyle(color: inkColor)))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _memos.length,
                  itemBuilder: (context, index) {
                    final memo = _memos[index];
                    return GestureDetector(
                      onTap: () => _addOrEditMemo(memo),
                      onLongPress: () => _showMemoOptions(memo),
                      child: _buildMemoRow(memo, tagColors[memo.colorIndex % tagColors.length]),
                    );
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
                Text(DateFormat('dd').format(memo.created), style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, height: 1.1, color: inkColor)),
                Text(DateFormat('EEE').format(memo.created), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 4),
                Text(DateFormat('HH:mm').format(memo.created), style: const TextStyle(fontSize: 10, color: Colors.grey)),
              ],
            ),
          ),
          Column(
            children: [
              Container(width: 4, height: 20, decoration: BoxDecoration(color: tagColor, borderRadius: BorderRadius.circular(2))),
              Expanded(child: Container(width: 1, color: Colors.grey.withOpacity(0.3))),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: paperColor, borderRadius: BorderRadius.circular(8), boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDarkMode ? 0.2 : 0.03), blurRadius: 8, offset: const Offset(0, 2))]),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('yyyy.MM.dd').format(memo.created), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 8),
                  if (memo.content.isNotEmpty)
                    Text(memo.content, style: TextStyle(fontSize: 15, height: 1.5, color: inkColor)),
                  if (memo.imagePath != null) ...[
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.file(File(memo.imagePath!), width: double.infinity, height: 120, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => const SizedBox()),
                    ),
                  ]
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================= 归档手帐页面 =================
class ArchivedMemosPage extends StatefulWidget {
  const ArchivedMemosPage({super.key});
  @override
  State<ArchivedMemosPage> createState() => _ArchivedMemosPageState();
}

class _ArchivedMemosPageState extends State<ArchivedMemosPage> {
  List<Memo> _memos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DB.getArchivedMemos();
    if (mounted) setState(() { _memos = list; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('手帐归档箱', style: TextStyle(color: inkColor))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _memos.isEmpty
              ? Center(child: Text('这里空空的，没有归档的手帐。', style: TextStyle(color: inkColor)))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _memos.length,
                  itemBuilder: (context, index) {
                    final memo = _memos[index];
                    return Card(
                      color: paperColor,
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        title: Text(memo.content, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: inkColor)),
                        subtitle: Text(DateFormat('yyyy.MM.dd HH:mm').format(memo.created), style: const TextStyle(color: Colors.grey)),
                        trailing: IconButton(
                          icon: Icon(Icons.unarchive, color: accentColor),
                          tooltip: '恢复',
                          onPressed: () async {
                            await DB.archiveMemo(memo.id, false);
                            _load();
                          },
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class ComposeMemoPage extends StatefulWidget {
  final Memo? existingMemo;
  const ComposeMemoPage({super.key, this.existingMemo});
  @override
  State<ComposeMemoPage> createState() => _ComposeMemoPageState();
}

class _ComposeMemoPageState extends State<ComposeMemoPage> {
  final TextEditingController _text = TextEditingController();
  int _selectedColor = 0;
  String? _imagePath;
  final List<Color> colors = [
    const Color(0xFFF8C8C8), const Color(0xFFC8E6C9), const Color(0xFFBBDEFB),
    const Color(0xFFFFE082), const Color(0xFFD1C4E9),
  ];

  @override
  void initState() {
    super.initState();
    if (widget.existingMemo != null) {
      _text.text = widget.existingMemo!.content;
      _selectedColor = widget.existingMemo!.colorIndex;
      _imagePath = widget.existingMemo!.imagePath;
    }
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final lettersDir = Directory('${dir.path}/letters');
    await lettersDir.create(recursive: true);
    final targetPath = '${lettersDir.path}/memo_${Uuid().v4()}.jpg';
    await File(picked.path).copy(targetPath);
    if (mounted) setState(() => _imagePath = targetPath);
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty && _imagePath == null) return;
    
    if (widget.existingMemo != null) {
      final updatedMemo = Memo(
        id: widget.existingMemo!.id, content: _text.text.trim(),
        createdAt: widget.existingMemo!.createdAt, colorIndex: _selectedColor,
        isArchived: widget.existingMemo!.isArchived, imagePath: _imagePath,
      );
      await DB.updateMemo(updatedMemo);
    } else {
      final newMemo = Memo(
        id: Uuid().v4(), content: _text.text.trim(), 
        createdAt: DateTime.now().millisecondsSinceEpoch, colorIndex: _selectedColor,
        isArchived: 0, imagePath: _imagePath,
      );
      await DB.insertMemo(newMemo);
    }
    
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingMemo != null;
    return Scaffold(
      appBar: AppBar(title: Text(isEditing ? '修改记录' : '新记录', style: TextStyle(color: inkColor))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _text, maxLines: 8, style: TextStyle(color: inkColor),
              decoration: InputDecoration(hintText: '记下此刻的心情...', hintStyle: const TextStyle(color: Colors.grey), border: const OutlineInputBorder(), filled: true, fillColor: paperColor)
            ),
            const SizedBox(height: 16),
            if (_imagePath != null)
              Stack(
                children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(_imagePath!), width: double.infinity, height: 180, fit: BoxFit.cover)),
                  Positioned(right: 8, top: 8, child: CircleAvatar(backgroundColor: Colors.black54, child: IconButton(icon: const Icon(Icons.close, color: Colors.white, size: 20), onPressed: () => setState(() => _imagePath = null)))),
                ],
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text('标签颜色: ', style: TextStyle(color: inkColor)),
                ...List.generate(colors.length, (index) {
                  return GestureDetector(
                    onTap: () => setState(() => _selectedColor = index),
                    child: Container(margin: const EdgeInsets.symmetric(horizontal: 4), width: 30, height: 30, decoration: BoxDecoration(color: colors[index], shape: BoxShape.circle, border: _selectedColor == index ? Border.all(color: inkColor, width: 2) : null)),
                  );
                }),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                OutlinedButton.icon(onPressed: _pickImage, icon: Icon(Icons.photo, color: inkColor), label: Text('添加照片', style: TextStyle(color: inkColor))),
                const Spacer(),
                FilledButton(onPressed: _save, child: Text(isEditing ? '保存修改' : '保存记录')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ================= 字卡库页面（带搜索与剪贴板导入导出） =================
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
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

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
        backgroundColor: paperColor,
        title: Text('批量添加字卡', style: TextStyle(color: inkColor)),
        content: TextField(
          controller: controller, maxLines: 8,
          style: TextStyle(color: inkColor),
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

  Future<void> _exportCards() async {
    final allText = _cards.map((e) => e.content).join('\n');
    await Clipboard.setData(ClipboardData(text: allText));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('字卡已全部复制到剪贴板，请去微信/备忘录粘贴保存！')));
    }
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data == null || data.text == null || data.text!.trim().isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('剪贴板是空的哦')));
      return;
    }
    final lines = data.text!.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    for (var line in lines) {
      await DB.insertWordCard(WordCard(id: Uuid().v4(), content: line));
    }
    _load();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('成功导入了 ${lines.length} 条字卡！')));
  }

  void _showEditDialog(WordCard card) {
    final controller = TextEditingController(text: card.content);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: paperColor,
        title: Text('编辑字卡', style: TextStyle(color: inkColor)),
        content: TextField(
          controller: controller, maxLines: 3,
          style: TextStyle(color: inkColor),
          decoration: const InputDecoration(border: OutlineInputBorder())
        ),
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
        backgroundColor: paperColor,
        title: Text('确认删除', style: TextStyle(color: inkColor)),
        content: Text('确定要删除选中的 ${_selectedIds.length} 条字卡吗？', style: TextStyle(color: inkColor)),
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
    final displayCards = _cards.where((c) => c.content.contains(_searchQuery)).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(_isSelectionMode ? '已选 ${_selectedIds.length} 项' : '我的专属字卡库', style: TextStyle(color: inkColor)),
        leading: _isSelectionMode
            ? IconButton(icon: Icon(Icons.close, color: inkColor), onPressed: () => setState(() { _isSelectionMode = false; _selectedIds.clear(); }))
            : null,
        actions: [
          if (_isSelectionMode) ...[
            IconButton(icon: Icon(Icons.select_all, color: inkColor), onPressed: () {
              setState(() {
                if (_selectedIds.length == displayCards.length) _selectedIds.clear();
                else _selectedIds.addAll(displayCards.map((e) => e.id));
              });
            }),
            IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: _deleteSelected),
          ] else ...[
            IconButton(icon: Icon(Icons.download, color: inkColor), tooltip: '导出到剪贴板', onPressed: _exportCards),
            IconButton(icon: Icon(Icons.upload, color: inkColor), tooltip: '从剪贴板导入', onPressed: _importFromClipboard),
            IconButton(icon: Icon(Icons.playlist_add, color: inkColor), tooltip: '手动批量添加', onPressed: _showBatchAddDialog),
          ]
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _searchController,
              style: TextStyle(color: inkColor),
              decoration: InputDecoration(
                hintText: '搜索字卡内容...', 
                hintStyle: const TextStyle(color: Colors.grey),
                prefixIcon: const Icon(Icons.search, color: Colors.grey),
                border: const OutlineInputBorder(), 
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                filled: true,
                fillColor: paperColor,
              ),
              onChanged: (val) {
                setState(() {
                  _searchQuery = val.trim();
                });
              },
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : displayCards.isEmpty
                    ? Center(child: Text(_searchQuery.isEmpty ? '还没有字卡，写几条试试吧～' : '没有找到匹配的字卡', style: TextStyle(color: inkColor)))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: displayCards.length,
                        itemBuilder: (context, index) {
                          final card = displayCards[index];
                          final isSelected = _selectedIds.contains(card.id);
                          return Card(
                            color: isSelected ? accentColor.withOpacity(0.3) : paperColor,
                            elevation: 0, margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: _isSelectionMode ? Checkbox(value: isSelected, onChanged: (val) => setState(() { if (val == true) _selectedIds.add(card.id); else _selectedIds.remove(card.id); })) : null,
                              title: Text(card.content, style: TextStyle(color: inkColor)),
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
        opened: 0, isFromPartner: 0, isArchived: 0,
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
      appBar: AppBar(title: Text('写信', style: TextStyle(color: inkColor))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: paperColor, borderRadius: BorderRadius.circular(4)),
              child: TextField(
                controller: _text, maxLines: 10,
                style: TextStyle(fontSize: 16, height: 1.8, fontFamily: 'serif', color: inkColor),
                decoration: const InputDecoration(hintText: '写给高维的你...', hintStyle: TextStyle(color: Colors.grey), border: InputBorder.none),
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
                OutlinedButton.icon(onPressed: _pickImage, icon: Icon(Icons.photo, color: inkColor), label: Text('照片', style: TextStyle(color: inkColor))),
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

// ================= 设置页 =================
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _minController = TextEditingController();
  final _maxController = TextEditingController();
  final _partnerNameController = TextEditingController(); 
  bool _hasPassword = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _minController.text = await DB.getSetting('minMinutes', '360');
    _maxController.text = await DB.getSetting('maxMinutes', '1440');
    _partnerNameController.text = await DB.getSetting('partnerName', '高维的你');
    final pwd = await DB.getSetting('appPassword', '');
    if (mounted) setState(() => _hasPassword = pwd.isNotEmpty);
  }

  Future<void> _saveSettings() async {
    final min = int.tryParse(_minController.text) ?? 360;
    final max = int.tryParse(_maxController.text) ?? 1440;
    final partnerName = _partnerNameController.text.trim();
    
    await DB.setSetting('minMinutes', min.toString());
    await DB.setSetting('maxMinutes', max.toString());
    await DB.setSetting('partnerName', partnerName.isEmpty ? '高维的你' : partnerName);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('设置已保存')));
      Navigator.pop(context);
    }
  }

  void _showThemePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: appBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: themeNotifier,
        builder: (context, currentTheme, child) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('选择界面主题', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: inkColor)),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 20, runSpacing: 20,
                    children: List.generate(appThemes.length, (index) {
                      final theme = appThemes[index];
                      final isSelected = currentTheme == index;
                      return GestureDetector(
                        onTap: () async {
                          themeNotifier.value = index;
                          await DB.setSetting('themeIndex', index.toString());
                          if (mounted) Navigator.pop(context);
                        },
                        child: Column(
                          children: [
                            Container(
                              width: 60, height: 60,
                              decoration: BoxDecoration(
                                color: theme['bg'], shape: BoxShape.circle,
                                border: Border.all(color: isSelected ? theme['accent'] : Colors.transparent, width: 3),
                                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 6, offset: const Offset(0, 3))]
                              ),
                              child: Center(child: Container(width: 20, height: 20, decoration: BoxDecoration(color: theme['accent'], shape: BoxShape.circle))),
                            ),
                            const SizedBox(height: 8),
                            Text(theme['name'], style: TextStyle(fontSize: 12, color: inkColor, fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
                          ],
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          );
        }
      ),
    );
  }

  void _showSecurityDialog() {
    final pwdController = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: paperColor,
        title: Text(_hasPassword ? '关闭密码锁' : '设置密码锁', style: TextStyle(color: inkColor)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_hasPassword ? '请输入当前密码以关闭：' : '请输入4位数字密码：', style: TextStyle(color: inkColor)),
            const SizedBox(height: 10),
            TextField(
              controller: pwdController, keyboardType: TextInputType.number, obscureText: true, maxLength: 6,
              style: TextStyle(color: inkColor),
              decoration: const InputDecoration(hintText: '••••', counterText: ''),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final input = pwdController.text.trim();
              if (input.length < 4) return;
              
              if (_hasPassword) {
                final old = await DB.getSetting('appPassword', '');
                if (input == old) {
                  await DB.setSetting('appPassword', '');
                  if (mounted) { Navigator.pop(context); _load(); }
                } else {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('密码错误')));
                }
              } else {
                await DB.setSetting('appPassword', input);
                if (mounted) { Navigator.pop(context); _load(); }
              }
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('设置', style: TextStyle(color: inkColor))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: Icon(Icons.color_lens_outlined, color: accentColor),
              title: Text('界面主题颜色', style: TextStyle(color: inkColor)),
              subtitle: Text('当前：${appThemes[themeNotifier.value]['name']}', style: const TextStyle(color: Colors.grey)),
              trailing: Icon(Icons.chevron_right, color: inkColor),
              onTap: _showThemePicker,
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: Icon(Icons.security, color: accentColor),
              title: Text('隐私安全密码锁', style: TextStyle(color: inkColor)),
              subtitle: Text(_hasPassword ? '已开启，保护你的秘密花园' : '未开启', style: const TextStyle(color: Colors.grey)),
              trailing: Switch(value: _hasPassword, activeColor: accentColor, onChanged: (val) => _showSecurityDialog()),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: Icon(Icons.style_outlined, color: accentColor),
              title: Text('我的专属字卡库', style: TextStyle(color: inkColor)), 
              subtitle: const Text('添加、编辑、批量管理回信字卡', style: TextStyle(color: Colors.grey)),
              trailing: Icon(Icons.chevron_right, color: inkColor),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CardBankPage())),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: paperColor, elevation: 0,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('🔠 字号大小调节', style: TextStyle(fontWeight: FontWeight.bold, color: inkColor)),
                  ValueListenableBuilder<double>(
                    valueListenable: fontScaleNotifier,
                    builder: (context, scale, child) {
                      return Slider(value: scale, min: 0.8, max: 1.6, activeColor: accentColor, onChanged: (val) => fontScaleNotifier.value = val);
                    }
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: Icon(Icons.calendar_month, color: accentColor),
              title: Text('心情日历', style: TextStyle(color: inkColor)),
              subtitle: const Text('用 Emoji 记录每天的心情', style: TextStyle(color: Colors.grey)),
              trailing: Icon(Icons.chevron_right, color: inkColor),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MoodCalendarScreen())),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: paperColor, elevation: 0,
            child: ListTile(
              leading: Icon(Icons.backup, color: accentColor),
              title: Text('一键备份数据', style: TextStyle(color: inkColor)),
              subtitle: const Text('将信件和照片打包保存', style: TextStyle(color: Colors.grey)),
              trailing: Icon(Icons.file_download, color: inkColor),
              onTap: () => BackupHelper.backupData(context),
            ),
          ),
          const SizedBox(height: 20),
          Text('✉️ 对方的专属称呼', style: TextStyle(fontWeight: FontWeight.bold, color: inkColor)),
          const SizedBox(height: 10),
          TextField(
            controller: _partnerNameController, style: TextStyle(color: inkColor),
            decoration: InputDecoration(labelText: '信头和落款显示的名字', hintText: '例如：夏以昼', border: const OutlineInputBorder(), filled: true, fillColor: paperColor, labelStyle: TextStyle(color: inkColor)),
          ),
          const SizedBox(height: 20),
          Text('⏱ 回信时间设置（单位：分钟）', style: TextStyle(fontWeight: FontWeight.bold, color: inkColor)),
          const SizedBox(height: 10),
          TextField(controller: _minController, keyboardType: TextInputType.number, style: TextStyle(color: inkColor), decoration: InputDecoration(labelText: '最少等待时间', border: const OutlineInputBorder(), filled: true, fillColor: paperColor, labelStyle: TextStyle(color: inkColor))),
          const SizedBox(height: 16),
          TextField(controller: _maxController, keyboardType: TextInputType.number, style: TextStyle(color: inkColor), decoration: InputDecoration(labelText: '最多等待时间', border: const OutlineInputBorder(), filled: true, fillColor: paperColor, labelStyle: TextStyle(color: inkColor))),
          const SizedBox(height: 24),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: _saveSettings, child: const Text('保存基本设置'))),
          const SizedBox(height: 40),
          const Center(child: Text('⚠️ 密码和数据仅保存在本机，忘记密码将无法找回，请谨慎设置。', style: TextStyle(fontSize: 12, color: Colors.grey), textAlign: TextAlign.center)),
        ],
      ),
    );
  }
}

// ================= 情绪日历页面 =================
class MoodCalendarScreen extends StatefulWidget {
  const MoodCalendarScreen({super.key});
  @override
  State<MoodCalendarScreen> createState() => _MoodCalendarScreenState();
}

class _MoodCalendarScreenState extends State<MoodCalendarScreen> {
  final List<String> emojis = ['😊', '🥰', '😐', '😢', '😠', '🥱', '🤩', '🥺'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('心情日历', style: TextStyle(color: inkColor))),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, crossAxisSpacing: 10, mainAxisSpacing: 10),
        itemCount: 30,
        itemBuilder: (context, index) {
          return GestureDetector(
            onTap: () => _showEmojiPicker(index),
            child: Container(
              decoration: BoxDecoration(color: paperColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: inkColor.withOpacity(0.1))),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('${index + 1}日', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 4),
                  const Text('🤍', style: TextStyle(fontSize: 24)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showEmojiPicker(int day) {
    showModalBottomSheet(
      context: context,
      backgroundColor: appBg,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Wrap(
          spacing: 20, runSpacing: 20,
          children: emojis.map((e) => GestureDetector(onTap: () { Navigator.pop(context); }, child: Text(e, style: const TextStyle(fontSize: 40)))).toList(),
        ),
      ),
    );
  }
}

// ================= 本地备份工具 =================
class BackupHelper {
  static Future<void> backupData(BuildContext context) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('正在打包数据，请稍候...')));
      final dbPath = p.join(await getDatabasesPath(), 'wind_letters.db');
      final dir = await getApplicationDocumentsDirectory();
      final lettersDir = Directory('${dir.path}/letters');

      final archive = Archive();
      final dbFile = File(dbPath);
      if (await dbFile.exists()) {
        final bytes = await dbFile.readAsBytes();
        archive.addFile(ArchiveFile('wind_letters.db', bytes.length, bytes));
      }

      if (await lettersDir.exists()) {
        final files = lettersDir.listSync();
        for (var file in files) {
          if (file is File) {
            final bytes = await file.readAsBytes();
            archive.addFile(ArchiveFile('letters/${p.basename(file.path)}', bytes.length, bytes));
          }
        }
      }

      final zipData = ZipEncoder().encode(archive);
      if (zipData != null) {
        final zipPath = '${dir.path}/wind_letter_backup.zip';
        final zipFile = File(zipPath);
        await zipFile.writeAsBytes(zipData);
        
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(zipPath)],
            text: '这是我的风の手帐信箱备份',
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('备份失败：$e')));
      }
    }
  }
}