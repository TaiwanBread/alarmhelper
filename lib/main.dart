import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const AndroidInitializationSettings initializationSettingsAndroid =
  AndroidInitializationSettings('@mipmap/ic_launcher');

  const InitializationSettings initializationSettings = InitializationSettings(
    android: initializationSettingsAndroid,
  );

  await flutterLocalNotificationsPlugin.initialize(
    initializationSettings,
  );

  runApp(const AntiOversleepApp());
}

class AntiOversleepApp extends StatelessWidget {
  const AntiOversleepApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '防賴床鬧鐘 APP',
      theme: ThemeData(
        primarySwatch: Colors.red,
        brightness: Brightness.dark,
      ),
      home: const AlarmScreen(),
    );
  }
}

class AlarmScreen extends StatefulWidget {
  const AlarmScreen({super.key});

  @override
  State<AlarmScreen> createState() => _AlarmScreenState();
}

class _AlarmScreenState extends State<AlarmScreen> with WidgetsBindingObserver {
  String _gameState = 'IDLE';
  TimeOfDay? _selectedTime;
  Timer? _currentTimeTimer;
  String _currentTimeString = '';

  int _countdownValue = 3;
  Timer? _gameTimer;

  final int _gridSize = 6;
  List<int> _answerPattern = [];
  List<int?> _userChoices = [];

  int _flashCount = 0;
  bool _isCircleLit = false;

  AudioPlayer? _audioPlayer;
  bool _hasTriggeredThisMinute = false;

  String _selectedCity = '高雄市';
  String _weatherInfo = '正在載入天氣資訊...';
  bool _isLoadingWeather = false;

  final List<String> _taiwanCities = [
    '基隆市', '臺北市', '新北市', '桃園市', '新竹市', '新竹縣', '苗栗縣',
    '臺中市', '彰化縣', '南投縣', '雲林縣', '嘉義市', '嘉義縣', '臺南市',
    '高雄市', '屏東縣', '宜蘭縣', '花蓮縣', '臺東縣', '澎湖縣', '金門縣', '連江縣'
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resetGameData();
    _startClockTicker();
    _loadSavedAlarmAndLocation();
    _requestNotificationPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _currentTimeTimer?.cancel();
    _gameTimer?.cancel();
    _audioPlayer?.dispose();
    super.dispose();
  }

  void _requestNotificationPermissions() {
    flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  Future<void> _loadSavedAlarmAndLocation() async {
    final prefs = await SharedPreferences.getInstance();
    final int? hour = prefs.getInt('alarm_hour');
    final int? minute = prefs.getInt('alarm_minute');
    final String? city = prefs.getString('user_city');

    setState(() {
      if (hour != null && minute != null) {
        _selectedTime = TimeOfDay(hour: hour, minute: minute);
      }
      if (city != null && _taiwanCities.contains(city)) {
        _selectedCity = city;
      }
    });
  }

  Future<void> _saveLocation(String city) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_city', city);
    setState(() {
      _selectedCity = city;
    });
  }

  // 升級版：依照當前時間判斷正確的氣象時段
  Future<void> _fetchWeatherData() async {
    setState(() {
      _isLoadingWeather = true;
      _weatherInfo = '正在為您連線中央氣象署...';
    });

    final String apiKey = 'CWA-B98C3A7E-17EC-45EE-AB1A-57E94E0ADA56';
    final String url = 'https://opendata.cwa.gov.tw/api/v1/rest/datastore/F-C0032-001'
        '?Authorization=$apiKey'
        '&locationName=${Uri.encodeComponent(_selectedCity)}'
        '&elementName=Wx,MinT,MaxT';

    try {
      final response = await http.get(Uri.parse(url), headers: {"Accept": "application/json"}).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final List<dynamic>? locationList = data['records']['location'];

        if (locationList != null && locationList.isNotEmpty) {
          final targetLocation = locationList[0];
          final List<dynamic>? weatherElements = targetLocation['weatherElement'];

          String wx = '未知';
          String minT = '??';
          String maxT = '??';

          final now = DateTime.now(); // 這裡抓的是模擬器當前時間

          if (weatherElements != null) {
            for (var element in weatherElements) {
              final String? name = element['elementName'];
              final List<dynamic>? times = element['time'];

              if (times != null && times.isNotEmpty) {
                // 改進邏輯：尋找最後一筆 startTime 小於等於現在時間的資料
                // 這保證了我們總是能抓到「當前正在執行」或「最近一個開始」的時段
                Map<String, dynamic> targetTimeSlot = times.last; // 預設取最後一筆

                for (var timeSlot in times) {
                  final DateTime start = DateTime.parse(timeSlot['startTime']);
                  if (now.isAfter(start) || now.isAtSameMomentAs(start)) {
                    targetTimeSlot = timeSlot;
                  }
                }

                final Map<String, dynamic>? parameter = targetTimeSlot['parameter'];
                if (parameter != null) {
                  if (name == 'Wx') wx = parameter['parameterName'] ?? '未知';
                  else if (name == 'MinT') minT = parameter['parameterName'] ?? '??';
                  else if (name == 'MaxT') maxT = parameter['parameterName'] ?? '??';
                }
              }
            }
          }

          setState(() {
            _weatherInfo = '今日天氣：$wx ｜ 預報氣溫：$minT°C ~ $maxT°C';
            _isLoadingWeather = false;
          });
          return;
        }
      }
    } catch (e) {
      setState(() {
        _weatherInfo = '連線異常，請稍後再試。';
        _isLoadingWeather = false;
      });
    }
  }

  // ... (以下程式碼其餘部分保持不變)
  Future<void> _saveAlarm(TimeOfDay time) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('alarm_hour', time.hour);
    await prefs.setInt('alarm_minute', time.minute);

    setState(() {
      _selectedTime = time;
      _gameState = 'IDLE';
      _hasTriggeredThisMinute = false;
    });
    _resetGameData();
  }

  Future<void> _cancelAlarm() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('alarm_hour');
    await prefs.remove('alarm_minute');
    setState(() {
      _selectedTime = null;
      _gameState = 'IDLE';
      _hasTriggeredThisMinute = false;
    });
    _stopAlarmSound();
    _resetGameData();
  }

  void _startClockTicker() {
    _currentTimeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final now = DateTime.now();
      if (!mounted) return;
      setState(() {
        _currentTimeString =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}";
      });

      if (now.second == 0) {
        _hasTriggeredThisMinute = false;
      }

      if (_selectedTime != null && _gameState == 'IDLE' && !_hasTriggeredThisMinute) {
        if (now.hour == _selectedTime!.hour && now.minute == _selectedTime!.minute) {
          _hasTriggeredThisMinute = true;
          _triggerAlarmAndPopUp();
        }
      }
    });
  }

  Future<void> _triggerAlarmAndPopUp() async {
    _resetGameData();
    setState(() => _gameState = 'ALARM');

    try {
      if (_audioPlayer != null) {
        await _audioPlayer!.stop();
        await _audioPlayer!.dispose();
      }
      _audioPlayer = AudioPlayer();
      await _audioPlayer!.setReleaseMode(ReleaseMode.loop);
      await _audioPlayer!.play(AssetSource('alarm.mp3'));
    } catch (e) {
      debugPrint("前台音效播放失敗: $e");
    }

    const RawResourceAndroidNotificationSound customSound = RawResourceAndroidNotificationSound('alarm');
    AndroidNotificationDetails androidNotificationDetails = AndroidNotificationDetails(
      'alarm_channel_id_v2',
      '防賴床終極喚醒通道',
      channelDescription: '解決模擬器沒聲音與強制彈出解謎畫面',
      importance: Importance.max,
      priority: Priority.max,
      fullScreenIntent: true,
      ongoing: true,
      sound: customSound,
      playSound: true,
    );

    await flutterLocalNotificationsPlugin.show(
      0,
      '賴床懲罰開始！',
      '請立刻解除 6x6 矩陣，否則鬧鐘不會自己停止！',
      NotificationDetails(android: androidNotificationDetails),
    );
  }

  Future<void> _stopAlarmSound() async {
    try {
      if (_audioPlayer != null) {
        await _audioPlayer!.stop();
        await _audioPlayer!.dispose();
        _audioPlayer = null;
      }
    } catch (e) {
      debugPrint("音效關閉失敗: $e");
    }
    await flutterLocalNotificationsPlugin.cancel(0);
  }

  void _resetGameData() {
    final random = Random();
    _answerPattern = List.generate(_gridSize, (_) => random.nextInt(_gridSize));
    _userChoices = List.generate(_gridSize, (_) => null);
    _flashCount = 0;
    _isCircleLit = false;
  }

  Future<void> _pickTime() async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime ?? TimeOfDay.now(),
    );
    if (picked != null) _saveAlarm(picked);
  }

  void _showLocationDialog() {
    String tempSelectedCity = _selectedCity;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('設定/更改居住縣市', style: TextStyle(color: Colors.amber)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('請從選單選擇所在的台灣縣市。', style: TextStyle(fontSize: 13, color: Colors.grey)),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              value: tempSelectedCity,
              decoration: const InputDecoration(
                labelText: '選擇縣市',
                border: OutlineInputBorder(),
              ),
              items: _taiwanCities.map((String city) {
                return DropdownMenuItem<String>(
                  value: city,
                  child: Text(city),
                );
              }).toList(),
              onChanged: (String? newValue) {
                if (newValue != null) {
                  tempSelectedCity = newValue;
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              _saveLocation(tempSelectedCity);
              Navigator.pop(context);
            },
            child: const Text('儲存地區'),
          )
        ],
      ),
    );
  }

  void _startChallenge() {
    _resetGameData();
    setState(() {
      _gameState = 'COUNTDOWN';
      _countdownValue = 3;
    });

    _gameTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdownValue > 1) {
        setState(() => _countdownValue--);
      } else {
        timer.cancel();
        _startFlashingStage();
      }
    });
  }

  void _startFlashingStage() {
    setState(() {
      _gameState = 'FLASHING';
      _flashCount = 0;
      _isCircleLit = true;
    });

    _gameTimer = Timer.periodic(const Duration(milliseconds: 400), (timer) {
      setState(() {
        _isCircleLit = !_isCircleLit;
        if (_isCircleLit) _flashCount++;
      });

      if (_flashCount >= 5 && !_isCircleLit) {
        timer.cancel();
        setState(() => _gameState = 'PLAYING');
      }
    });
  }

  void _checkAnswer() {
    if (_userChoices.contains(null)) return;

    bool isAllCorrect = true;
    for (int i = 0; i < _gridSize; i++) {
      if (_userChoices[i] != _answerPattern[i]) {
        isAllCorrect = false;
        break;
      }
    }

    if (isAllCorrect) {
      _stopAlarmSound();
      setState(() => _gameState = 'SUCCESS');
      _fetchWeatherData();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('點擊錯誤！鬧鐘持續狂響並刷新題目！', textAlign: TextAlign.center), backgroundColor: Colors.red),
      );
      setState(() {
        _gameState = 'ALARM';
        _resetGameData();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '防賴床鬧鐘',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Colors.amber, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              Text('現在時間: $_currentTimeString', style: const TextStyle(fontSize: 18, color: Colors.grey)),
              const SizedBox(height: 30),
              Expanded(child: Center(child: _buildGameContent())),
              const SizedBox(height: 20),
              _buildBottomStatus(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGameContent() {
    switch (_gameState) {
      case 'IDLE':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.alarm, size: 80, color: Colors.greenAccent),
            const SizedBox(height: 15),
            _selectedTime == null
                ? const Text('尚未設定鬧鐘時間', style: TextStyle(fontSize: 20))
                : Text(
              '鬧鐘常駐中：${_selectedTime!.format(context)}',
              style: const TextStyle(fontSize: 24, color: Colors.greenAccent, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 15),
            Chip(
              avatar: const Icon(Icons.location_on, color: Colors.redAccent),
              label: Text('居住地區: $_selectedCity', style: const TextStyle(fontSize: 14)),
              deleteIcon: const Icon(Icons.edit, size: 18, color: Colors.amber),
              onDeleted: _showLocationDialog,
            ),
            const SizedBox(height: 25),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ElevatedButton.icon(
                  icon: const Icon(Icons.alarm_add),
                  label: Text(_selectedTime == null ? '設定鬧鐘' : '修改鬧鐘'),
                  onPressed: _pickTime,
                ),
                if (_selectedTime != null) ...[
                  const SizedBox(width: 15),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.delete),
                    label: const Text('關閉鬧鐘'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.grey.shade800),
                    onPressed: _cancelAlarm,
                  ),
                ]
              ],
            ),
          ],
        );

      case 'ALARM':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.alarm_on, size: 120, color: Colors.redAccent),
            const SizedBox(height: 20),
            const Text('!!! 嗶嗶嗶 !!! 鬧鐘狂響中 !!!', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.red)),
            const SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 15)),
              onPressed: _startChallenge,
              child: const Text('接受挑戰', style: TextStyle(fontSize: 18, color: Colors.white)),
            ),
          ],
        );

      case 'COUNTDOWN':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('張大眼睛看好閃爍位置！', style: TextStyle(fontSize: 20, color: Colors.redAccent)),
            const SizedBox(height: 20),
            Text('$_countdownValue', style: const TextStyle(fontSize: 100, fontWeight: FontWeight.bold, color: Colors.amber)),
          ],
        );

      case 'FLASHING':
      case 'PLAYING':
        return _buildGrid();

      case 'SUCCESS':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.check_circle_outline, size: 100, color: Colors.green),
            const SizedBox(height: 15),
            const Text('挑戰成功！鬧鐘已關閉。', style: TextStyle(fontSize: 24, color: Colors.green, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),

            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: Colors.grey.shade900,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.withOpacity(0.5)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.wb_sunny_outlined, color: Colors.amber),
                      const SizedBox(width: 8),
                      Text('$_selectedCity 的今日天氣', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _isLoadingWeather
                      ? const CircularProgressIndicator(color: Colors.amber)
                      : Text(_weatherInfo, style: const TextStyle(fontSize: 16, color: Colors.white70), textAlign: TextAlign.center),
                ],
              ),
            ),

            const SizedBox(height: 30),
            OutlinedButton(
              onPressed: () {
                _resetGameData();
                setState(() => _gameState = 'IDLE');
              },
              child: const Text('返回主畫面'),
            ),
          ],
        );
      default:
        return const SizedBox();
    }
  }

  Widget _buildGrid() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(_gridSize, (rowIndex) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(_gridSize, (colIndex) {
            bool isTarget = _answerPattern[rowIndex] == colIndex;
            Color circleColor = Colors.grey.shade700;

            if (_gameState == 'FLASHING') {
              if (isTarget && _isCircleLit) circleColor = Colors.amber;
            } else if (_gameState == 'PLAYING') {
              if (_userChoices[rowIndex] == colIndex) circleColor = Colors.blue;
            }

            return GestureDetector(
              onTap: _gameState == 'PLAYING' ? () {
                setState(() => _userChoices[rowIndex] = colIndex);
                if (!_userChoices.contains(null)) _checkAnswer();
              } : null,
              child: Container(
                margin: const EdgeInsets.all(6.0),
                width: 40, height: 40,
                decoration: BoxDecoration(
                  color: circleColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _gameState == 'PLAYING' && _userChoices[rowIndex] == colIndex ? Colors.white : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
            );
          }),
        );
      }),
    );
  }

  Widget _buildBottomStatus() {
    if (_gameState == 'FLASHING') return const Text('鬧鐘狂響中！請仔細記住閃爍位置...', style: TextStyle(fontSize: 16, color: Colors.redAccent, fontWeight: FontWeight.bold));
    if (_gameState == 'PLAYING') return const Text('鬧鐘狂響中！請點擊每行剛剛閃爍的圓圈！', style: TextStyle(fontSize: 16, color: Colors.blueAccent, fontWeight: FontWeight.bold));
    return const SizedBox();
  }
}