import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BLE Table Locator',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const LocatorPage(),
    );
  }
}

class LocatorPage extends StatefulWidget {
  const LocatorPage({super.key});

  @override
  State<LocatorPage> createState() => _LocatorPageState();
}

class _LocatorPageState extends State<LocatorPage> {
  static const String _url =
      'https://game-position-default-rtdb.europe-west1.firebasedatabase.app/Monopoly.json';

  Timer? _timer;

  double? e1;
  double? e2;
  double? e3;
  double? e4;

  Offset estimatedPosition = const Offset(0.5, 0.5);
  int activeTableIndex = 4;

  String statusText = 'Bağlanıyor...';
  String lastRawData = '-';
  String? errorText;
  DateTime? lastUpdateTime;

  static const double txPower = -59;
  static const double pathLossExponent = 2.2;
  static const double alpha = 0.35;

  @override
  void initState() {
    super.initState();
    _fetchData();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _fetchData();
    });
  }

  Future<void> _fetchData() async {
    try {
      final response = await http.get(Uri.parse(_url));

      debugPrint('HTTP STATUS: ${response.statusCode}');
      debugPrint('HTTP BODY: ${response.body}');

      if (response.statusCode != 200) {
        setState(() {
          statusText = 'HTTP hata oluştu.';
          errorText = 'Status code: ${response.statusCode}';
        });
        return;
      }

      final decoded = jsonDecode(response.body);

      if (decoded == null) {
        setState(() {
          statusText = 'Veri bulundu ama node boş.';
          lastRawData = 'null';
          errorText = null;
        });
        return;
      }

      if (decoded is! Map) {
        setState(() {
          statusText = 'Veri geldi ama Map formatında değil.';
          lastRawData = decoded.toString();
          errorText = 'Beklenen format: {E1: -62, E2: -77, E3: -71, E4: -66}';
        });
        return;
      }

      final newE1 = _parseRssi(decoded['E1']);
      final newE2 = _parseRssi(decoded['E2']);
      final newE3 = _parseRssi(decoded['E3']);
      final newE4 = _parseRssi(decoded['E4']);

      final result = _estimatePosition(
        e1: newE1,
        e2: newE2,
        e3: newE3,
        e4: newE4,
        previous: estimatedPosition,
      );

      setState(() {
        e1 = newE1;
        e2 = newE2;
        e3 = newE3;
        e4 = newE4;
        estimatedPosition = result.position;
        activeTableIndex = result.tableIndex;
        lastRawData = decoded.toString();
        lastUpdateTime = DateTime.now();
        statusText = 'Veri alındı ve konum hesaplandı.';
        errorText = null;
      });
    } catch (e) {
      debugPrint('FETCH ERROR: $e');
      setState(() {
        statusText = 'Veri alınırken hata oluştu.';
        errorText = e.toString();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  double? _parseRssi(dynamic value) {
    if (value == null) return null;

    double? rssi;
    if (value is int) {
      rssi = value.toDouble();
    } else if (value is double) {
      rssi = value;
    } else {
      rssi = double.tryParse(value.toString());
    }

    if (rssi == null) return null;
    if (rssi == 0) return null;
    if (rssi > 0) return null;
    if (rssi < -120) return null;

    return rssi;
  }

  _LocationResult _estimatePosition({
    required double? e1,
    required double? e2,
    required double? e3,
    required double? e4,
    required Offset previous,
  }) {
    final anchors = <_Anchor>[
      _Anchor('E1', const Offset(0, 0), e1),
      _Anchor('E2', const Offset(1, 0), e2),
      _Anchor('E3', const Offset(1, 1), e3),
      _Anchor('E4', const Offset(0, 1), e4),
    ];

    final validAnchors = anchors.where((a) => a.rssi != null).toList();

    if (validAnchors.isEmpty) {
      return _LocationResult(
        position: previous,
        tableIndex: _pointToTable(previous),
      );
    }

    double totalWeight = 0;
    double weightedX = 0;
    double weightedY = 0;

    for (final anchor in validAnchors) {
      final distance = _rssiToDistance(anchor.rssi!);
      final weight = 1 / max(distance * distance, 0.0001);

      weightedX += anchor.position.dx * weight;
      weightedY += anchor.position.dy * weight;
      totalWeight += weight;
    }

    var x = weightedX / totalWeight;
    var y = weightedY / totalWeight;

    x = (previous.dx * (1 - alpha)) + (x * alpha);
    y = (previous.dy * (1 - alpha)) + (y * alpha);

    x = x.clamp(0.0, 1.0);
    y = y.clamp(0.0, 1.0);

    final position = Offset(x, y);
    final tableIndex = _pointToTable(position);

    return _LocationResult(position: position, tableIndex: tableIndex);
  }

  double _rssiToDistance(double rssi) {
    final exponent = (txPower - rssi) / (10 * pathLossExponent);
    return pow(10, exponent).toDouble();
  }

  int _pointToTable(Offset p) {
    int col = (p.dx * 3).floor();
    int row = (p.dy * 3).floor();

    if (col < 0) col = 0;
    if (col > 2) col = 2;
    if (row < 0) row = 0;
    if (row > 2) row = 2;

    return row * 3 + col;
  }

  String _tableName(int index) => 'M${index + 1}';

  String _formatTime(DateTime? dt) {
    if (dt == null) return '-';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final currentTable = _tableName(activeTableIndex);

    return Scaffold(
      appBar: AppBar(
        title: const Text('BLE Konum / Masa Bölgesi'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _infoPanel(currentTable),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _rssiCard('E1', e1),
                  _rssiCard('E2', e2),
                  _rssiCard('E3', e3),
                  _rssiCard('E4', e4),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: Stack(
                        children: [
                          GridView.builder(
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: 9,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  mainAxisSpacing: 8,
                                  crossAxisSpacing: 8,
                                ),
                            itemBuilder: (context, index) {
                              final isActive = index == activeTableIndex;

                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 250),
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? Colors.green.withOpacity(0.35)
                                      : Colors.white10,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: isActive
                                        ? Colors.greenAccent
                                        : Colors.white24,
                                    width: isActive ? 2.5 : 1,
                                  ),
                                  boxShadow: isActive
                                      ? [
                                          BoxShadow(
                                            color: Colors.greenAccent
                                                .withOpacity(0.25),
                                            blurRadius: 12,
                                            spreadRadius: 2,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Center(
                                  child: Text(
                                    _tableName(index),
                                    style: TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.bold,
                                      color: isActive
                                          ? Colors.greenAccent
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final size = constraints.biggest;
                              final dotX = estimatedPosition.dx * size.width;
                              final dotY = estimatedPosition.dy * size.height;

                              return Stack(
                                children: [
                                  CustomPaint(
                                    size: size,
                                    painter: GridPainter(),
                                  ),
                                  Positioned(
                                    left: dotX - 10,
                                    top: dotY - 10,
                                    child: Container(
                                      width: 20,
                                      height: 20,
                                      decoration: BoxDecoration(
                                        color: Colors.redAccent,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const Positioned(
                                    left: 6,
                                    top: 6,
                                    child: _CornerLabel('E1'),
                                  ),
                                  const Positioned(
                                    right: 6,
                                    top: 6,
                                    child: _CornerLabel('E2'),
                                  ),
                                  const Positioned(
                                    right: 6,
                                    bottom: 6,
                                    child: _CornerLabel('E3'),
                                  ),
                                  const Positioned(
                                    left: 6,
                                    bottom: 6,
                                    child: _CornerLabel('E4'),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoPanel(String currentTable) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Durum: $statusText',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text('Tahmini Bölge: $currentTable'),
          Text(
            'Koordinat: x=${estimatedPosition.dx.toStringAsFixed(2)}  y=${estimatedPosition.dy.toStringAsFixed(2)}',
          ),
          Text('Son Güncelleme: ${_formatTime(lastUpdateTime)}'),
          const SizedBox(height: 8),
          const Text(
            'Veri kaynağı:',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text('/Monopoly.json (REST)'),
          const SizedBox(height: 8),
          const Text(
            'Gelen ham veri:',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(lastRawData),
          if (errorText != null) ...[
            const SizedBox(height: 8),
            const Text(
              'Hata:',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.redAccent,
              ),
            ),
            Text(errorText!, style: const TextStyle(color: Colors.redAccent)),
          ],
        ],
      ),
    );
  }

  Widget _rssiCard(String label, double? value) {
    return Container(
      width: 110,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            value == null ? '--' : value.toStringAsFixed(0),
            style: const TextStyle(fontSize: 22),
          ),
        ],
      ),
    );
  }
}

class _Anchor {
  final String name;
  final Offset position;
  final double? rssi;

  _Anchor(this.name, this.position, this.rssi);
}

class _LocationResult {
  final Offset position;
  final int tableIndex;

  _LocationResult({required this.position, required this.tableIndex});
}

class _CornerLabel extends StatelessWidget {
  final String text;
  const _CornerLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}

class GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    final w = size.width;
    final h = size.height;

    canvas.drawLine(Offset(w / 3, 0), Offset(w / 3, h), paint);
    canvas.drawLine(Offset(2 * w / 3, 0), Offset(2 * w / 3, h), paint);
    canvas.drawLine(Offset(0, h / 3), Offset(w, h / 3), paint);
    canvas.drawLine(Offset(0, 2 * h / 3), Offset(w, 2 * h / 3), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
