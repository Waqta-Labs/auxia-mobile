import 'package:auxia_mobile/core/connectivity/connectivity_monitor.dart';
import 'package:auxia_mobile/core/sync/outbox_repository.dart';
import 'package:auxia_mobile/core/sync/sync_cubit.dart';
import 'package:auxia_mobile/core/sync/sync_engine.dart';
import 'package:auxia_mobile/emergencymanagement/application/citizen_report_sync.dart';
import 'package:auxia_mobile/emergencymanagement/domain/model/citizen_report.dart';
import 'package:auxia_mobile/emergencymanagement/infrastructure/persistence/sqlite_citizen_report_repository.dart';
import 'package:auxia_mobile/emergencymanagement/interfaces/mesh_cubit.dart';
import 'package:auxia_mobile/emergencymanagement/interfaces/pages/my_reports/my_reports_cubit.dart';
import 'package:auxia_mobile/emergencymanagement/interfaces/pages/my_reports/my_reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../../helpers/test_app.dart';

void main() {
  late Database db;
  late SqliteCitizenReportRepository reports;
  late FakeSyncController sync;

  setUp(() async {
    db = await openTestDatabase();
    reports = SqliteCitizenReportRepository(db);
    sync = FakeSyncController();
  });

  tearDown(() => db.close());

  CitizenReport report(
    String code,
    HelpCategory category,
    CitizenReportStatus status, {
    double? score,
    int? eta,
    DateTime? acceptedAt,
  }) => CitizenReport(
    id: code,
    code: code,
    category: category,
    reportedAt: DateTime.now().subtract(const Duration(minutes: 18)),
    status: status,
    score: score,
    etaMinutes: eta,
    acceptedAt: acceptedAt,
  );

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final service = MyReportsService(
      reports,
      FakeCitizenReportGateway(),
      outbox: OutboxRepository(db),
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => MeshCubit.off()),
          BlocProvider(create: (_) => SyncCubit(sync)),
          BlocProvider(create: (_) => MyReportsCubit(service)..start()),
        ],
        child: localizedApp(const MyReportsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a report that could not be sent says it is retrying', (
    tester,
  ) async {
    await reports.save(
      report('SR-0003', HelpCategory.medical, CitizenReportStatus.saved),
    );
    final outbox = OutboxRepository(db);
    await outbox.enqueue(
      type: 'citizen_report',
      payload: const {'reportId': 'SR-0003'},
      id: 'SR-0003',
    );
    await outbox.reschedule(
      'SR-0003',
      attempts: 2,
      nextAttemptAt: DateTime.now().add(const Duration(seconds: 10)),
      error: 'No connection',
    );
    await pump(tester);

    expect(find.text('Reintento de envío · intento 2'), findsOneWidget);
  });

  testWidgets('shows each report with its step and label', (tester) async {
    await reports.save(
      report('SR-0412', HelpCategory.medical, CitizenReportStatus.saved),
    );
    await reports.save(
      report('SR-0411', HelpCategory.rescue, CitizenReportStatus.transmitting),
    );
    await reports.save(
      report(
        'SR-0398',
        HelpCategory.medical,
        CitizenReportStatus.prioritized,
        score: 93.6,
      ),
    );
    await reports.save(
      report(
        'SR-0377',
        HelpCategory.supplies,
        CitizenReportStatus.brigadeOnTheWay,
        eta: 12,
      ),
    );

    await pump(tester);

    expect(find.text('4 REPORTES EN ESTE TELÉFONO'), findsOneWidget);
    expect(find.text('SR-0412 · Médico'), findsOneWidget);
    expect(find.text('Guardado en dispositivo'), findsOneWidget);
    expect(find.text('Transmitiendo…'), findsOneWidget);
    expect(find.text('Prioridad crítica · 94 de 100'), findsOneWidget);
    expect(find.text('Brigada en camino · ETA 12 min'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Paso 4 de 4')), findsOneWidget);
  });

  testWidgets('a report a nearby phone took says it left over Mesh', (
    tester,
  ) async {
    await reports.save(
      report('SR-0430', HelpCategory.supplies, CitizenReportStatus.sentByMesh),
    );

    await pump(tester);

    expect(
      find.text('Enviado por Mesh · esperando señal de otro teléfono'),
      findsOneWidget,
    );
    expect(find.text('Guardado en dispositivo'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Paso 2 de 4')), findsOneWidget);
  });

  testWidgets('a received report says it waits for its priority', (
    tester,
  ) async {
    await reports.save(
      report('SR-0420', HelpCategory.rescue, CitizenReportStatus.received),
    );

    await pump(tester);

    expect(find.text('Recibido · esperando prioridad'), findsOneWidget);
    expect(find.text('Transmitiendo…'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Paso 2 de 4')), findsOneWidget);
  });

  testWidgets('an accepted report says when the command center took it', (
    tester,
  ) async {
    await reports.save(
      report(
        'SR-0430',
        HelpCategory.rescue,
        CitizenReportStatus.accepted,
        score: 48,
        acceptedAt: DateTime(2026, 11, 24, 14, 32),
      ),
    );

    await pump(tester);

    expect(
      find.text('Aceptado por el centro de mando · 14:32'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Paso 3 de 4')), findsOneWidget);
  });

  testWidgets('without eta the brigade label leaves no gap', (tester) async {
    await reports.save(
      report(
        'SR-0377',
        HelpCategory.supplies,
        CitizenReportStatus.brigadeOnTheWay,
      ),
    );

    await pump(tester);

    expect(find.text('Brigada en camino'), findsOneWidget);
    expect(find.textContaining('ETA'), findsNothing);
  });

  testWidgets('offline, it shows no signal and unavailable channels', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Sin señal'), findsOneWidget);
    expect(find.bySemanticsLabel('Celular · no disponible'), findsOneWidget);
    expect(find.bySemanticsLabel('Mesh · apagado'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Satélite · este teléfono no lo permite'),
      findsOneWidget,
    );
    // Written, not only a coral dot.
    expect(find.text('Mesh · apagado'), findsOneWidget);
    expect(
      find.text(
        'Sin conexión: tus reportes esperan en el teléfono y se envían '
        'solos al volver la señal.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Aún no enviaste reportes'), findsOneWidget);
  });

  testWidgets('a prioritized report says its level on a scale of 100', (
    tester,
  ) async {
    for (final (code, score) in [
      ('SR-0501', 80.0),
      ('SR-0502', 50.0),
      ('SR-0503', 30.4),
      ('SR-0504', 12.0),
    ]) {
      await reports.save(
        report(
          code,
          HelpCategory.supplies,
          CitizenReportStatus.prioritized,
          score: score,
        ),
      );
    }

    await pump(tester);

    expect(find.text('Prioridad crítica · 80 de 100'), findsOneWidget);
    expect(find.text('Prioridad alta · 50 de 100'), findsOneWidget);
    expect(find.text('Prioridad media · 30 de 100'), findsOneWidget);
    expect(find.text('Prioridad baja · 12 de 100'), findsOneWidget);
  });

  testWidgets('online, it says which channel the reports leave by', (
    tester,
  ) async {
    sync = FakeSyncController(
      const SyncState(network: NetworkStatus({NetworkChannel.wifi})),
    );

    await pump(tester);

    expect(find.text('Tus reportes se envían por Wi-Fi.'), findsOneWidget);
    expect(find.textContaining('Sin conexión'), findsNothing);
  });

  testWidgets('forcing the retry asks the sync engine', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Volver a enviar ahora'));
    await tester.pumpAndSettle();

    expect(sync.retryCalls, 1);
  });

  testWidgets('a report opens its detail in a bottom sheet', (tester) async {
    await reports.save(
      report(
        'SR-0001',
        HelpCategory.rescue,
        CitizenReportStatus.saved,
      ).withDetail(const EmergencyDetail(children: 3)),
    );
    await pump(tester);

    await tester.tap(find.text('SR-0001 · Rescate'));
    await tester.pumpAndSettle();

    expect(find.text('Niños: 3'), findsOneWidget);
    expect(find.text('Sin ubicación GPS'), findsOneWidget);
  });
}
