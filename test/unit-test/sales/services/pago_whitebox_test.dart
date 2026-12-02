import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:iventi/shared/exceptions/BusinessException.dart';
import 'package:iventi/shared/exceptions/DatabaseException.dart';
import 'package:iventi/features/sales/services/PagoService.dart';
import 'package:iventi/features/sales/entities/VentaEntity.dart';
import 'package:iventi/features/sales/entities/ReciboEntity.dart';
import 'package:iventi/features/sales/enums/EstadoVenta.dart';
import 'package:iventi/features/clients/entities/ClienteEntity.dart';

import '../../../mocks_mocks.dart';

class _FakeConnection implements Connection {
  final List<String> executed = [];
  final List<Map<String, Object?>> parameters = [];
  bool failOnUpdate = false;

  @override
  Future<Result> execute(Object query,
      {Object? parameters,
      bool ignoreRows = false,
      QueryMode? queryMode,
      Duration? timeout}) async {
    // Sql.named construye SqlImpl; su campo sql contiene la sentencia original.
    final sql =
        query is Sql ? (query as dynamic).sql as String : query.toString();
    executed.add(sql);
    if (parameters is Map<String, Object?>) {
      this.parameters.add(Map<String, Object?>.from(parameters));
    }
    if (failOnUpdate && sql.startsWith('UPDATE ventas')) {
      throw Exception('fallo genérico en UPDATE');
    }
    return Result(rows: [], affectedRows: 0, schema: ResultSchema([]));
  }

  @override
  Future<Statement> prepare(Object query) => throw UnimplementedError();
  @override
  Future<R> run<R>(Future<R> Function(Session session) fn,
          {SessionSettings? settings}) =>
      throw UnimplementedError();
  @override
  Future<R> runTx<R>(Future<R> Function(TxSession session) fn,
          {TransactionSettings? settings}) =>
      throw UnimplementedError();
  @override
  Future<void> close({bool force = false}) async {}
  @override
  bool get isOpen => true;
  @override
  Future<void> get closed async {}
  @override
  ConnectionInfo get info => throw UnimplementedError();
  @override
  Channels get channels => throw UnimplementedError();
}

late MockPostgresDatasource mockDatasource;
late MockIVentaRepository mockVentaRepository;
late MockIReciboRepository mockReciboRepository;
late MockIClienteRepository mockClienteRepository;
late _FakeConnection _fakeConnection;
late PagoService pagoService;

VentaEntity _venta(int id,
        {double total = 100,
        double cancelado = 0,
        EstadoVenta estado = EstadoVenta.PENDIENTE,
        int? idCliente}) =>
    VentaEntity(
      idVenta: id,
      idCliente: idCliente,
      idUsuario: 1,
      montoTotal: total,
      montoCancelado: cancelado,
      estado: estado,
      esCredito: true,
      vendidoEn: DateTime(2025),
      creadoEn: DateTime(2025),
    );

ClienteEntity _cliente() => ClienteEntity(
      idCliente: 5,
      nombres: 'Cliente de prueba',
      creadoEn: DateTime(2025),
    );

ReciboEntity _recibo({int idVenta = 1, double monto = 10}) => ReciboEntity(
      idRecibo: 1,
      idVenta: idVenta,
      idUsuario: 1,
      montoCancelado: monto,
      pagadoEn: DateTime(2025),
      creadoEn: DateTime(2025),
    );

void main() {
  setUpAll(() async {
    await dotenv.load(fileName: '.env.test');
  });

  setUp(() {
    mockDatasource = MockPostgresDatasource();
    mockVentaRepository = MockIVentaRepository();
    mockReciboRepository = MockIReciboRepository();
    mockClienteRepository = MockIClienteRepository();
    _fakeConnection = _FakeConnection();
    pagoService = PagoService(mockDatasource, mockVentaRepository,
        mockReciboRepository, mockClienteRepository);
    when(mockDatasource.connection).thenAnswer((_) async => _fakeConnection);
  });

  group('PagoService.registrarPago', () {
    test('WB-PAG-01 monto cero se rechaza antes de consultar repositorios',
        () async {
      await expectLater(
        pagoService.registrarPago(1, 0, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', 'El monto debe ser mayor a 0')),
      );
      verifyZeroInteractions(mockVentaRepository);
      verifyZeroInteractions(mockReciboRepository);
      verifyZeroInteractions(mockClienteRepository);
    });

    test('WB-PAG-02 venta inexistente lanza Venta no encontrada', () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => null);
      await expectLater(
        pagoService.registrarPago(1, 50, 1),
        throwsA(isA<BusinessException>()
            .having((e) => e.mensaje, 'mensaje', 'Venta no encontrada')),
      );
    });

    test('WB-PAG-03 venta anulada no admite pagos', () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1, estado: EstadoVenta.ANULADA));
      await expectLater(
        pagoService.registrarPago(1, 10, 1),
        throwsA(isA<BusinessException>().having((e) => e.mensaje, 'mensaje',
            'No se puede pagar una venta anulada')),
      );
    });

    test('WB-PAG-04 igualdad del total cancelado se considera pagada',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1, total: 100, cancelado: 100));
      await expectLater(
        pagoService.registrarPago(1, 10, 1),
        throwsA(isA<BusinessException>().having((e) => e.mensaje, 'mensaje',
            'La venta ya esta completamente pagada')),
      );
    });

    test('WB-PAG-05 exceder saldo por 0.01 no inicia la transacción', () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1, total: 100, cancelado: 40));
      await expectLater(
        pagoService.registrarPago(1, 60.01, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', 'El monto excede el saldo pendiente')),
      );
      expect(_fakeConnection.executed, isNot(contains('BEGIN')));
    });

    test('WB-PAG-06 saldo exacto registra recibo y actualiza al cliente',
        () async {
      final recibo = _recibo(idVenta: 1, monto: 60);
      when(mockVentaRepository.obtenerVentaPorId(1)).thenAnswer(
          (_) async => _venta(1, total: 100, cancelado: 40, idCliente: 5));
      when(mockVentaRepository.actualizarMontoCanceladoVenta(1, 60))
          .thenAnswer((_) async {});
      when(mockReciboRepository.crearReciboConRequest(any))
          .thenAnswer((_) async => recibo);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      expect(await pagoService.registrarPago(1, 60, 1), same(recibo));
      expect(_fakeConnection.executed, ['BEGIN', 'COMMIT']);
      verifyInOrder([
        mockVentaRepository.actualizarMontoCanceladoVenta(1, 60),
        mockReciboRepository.crearReciboConRequest(any),
        mockClienteRepository.actualizarEstadoDeudor(5),
      ]);
      verify(mockDatasource.markTransaction(true)).called(1);
      verify(mockDatasource.markTransaction(false)).called(1);
    });

    test('WB-PAG-07 pago sin cliente no actualiza estado deudor', () async {
      final recibo = _recibo(idVenta: 1, monto: 30);
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1));
      when(mockVentaRepository.actualizarMontoCanceladoVenta(1, 30))
          .thenAnswer((_) async {});
      when(mockReciboRepository.crearReciboConRequest(any))
          .thenAnswer((_) async => recibo);

      expect(await pagoService.registrarPago(1, 30, 1), same(recibo));
      verifyNever(mockClienteRepository.actualizarEstadoDeudor(any));
    });

    test('WB-PAG-08 error al crear recibo revierte y se traduce', () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1));
      when(mockVentaRepository.actualizarMontoCanceladoVenta(1, 30))
          .thenAnswer((_) async {});
      when(mockReciboRepository.crearReciboConRequest(any))
          .thenThrow(DatabaseException('Error de recibo'));

      await expectLater(
        pagoService.registrarPago(1, 30, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', contains('Error al registrar pago'))),
      );
      expect(_fakeConnection.executed, ['BEGIN', 'ROLLBACK']);
      verify(mockDatasource.markTransaction(false)).called(1);
    });

    test('WB-PAG-09 fallo de deudor tras commit produce rollback tardío',
        () async {
      // Hallazgo H-01: el catch también captura el fallo ocurrido después del COMMIT.
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(1, idCliente: 5));
      when(mockVentaRepository.actualizarMontoCanceladoVenta(1, 30))
          .thenAnswer((_) async {});
      when(mockReciboRepository.crearReciboConRequest(any))
          .thenAnswer((_) async => _recibo(idVenta: 1, monto: 30));
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenThrow(DatabaseException('fallo deudor'));

      await expectLater(
        pagoService.registrarPago(1, 30, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', contains('Error al registrar pago'))),
      );
      expect(_fakeConnection.executed, ['BEGIN', 'COMMIT', 'ROLLBACK']);
      verify(mockDatasource.markTransaction(false)).called(2);
    });
  });

  group('PagoService.registrarPagoCliente', () {
    test('WB-PGC-01 monto negativo es rechazado', () async {
      await expectLater(
        pagoService.registrarPagoCliente(5, -1, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', 'El monto debe ser mayor a 0')),
      );
      verifyZeroInteractions(mockClienteRepository);
      verifyZeroInteractions(mockVentaRepository);
    });

    test('WB-PGC-02 cliente inexistente lanza excepción de negocio', () async {
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => null);
      await expectLater(
        pagoService.registrarPagoCliente(5, 10, 1),
        throwsA(isA<BusinessException>()
            .having((e) => e.mensaje, 'mensaje', 'Cliente no encontrado')),
      );
    });

    test('WB-PGC-03 lista vacía revierte y conserva excepción de negocio',
        () async {
      // Hallazgo H-06: la excepción propia se repropaga tras ROLLBACK.
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => []);
      await expectLater(
        pagoService.registrarPagoCliente(5, 10, 1),
        throwsA(isA<BusinessException>().having((e) => e.mensaje, 'mensaje',
            'El cliente no tiene ventas pendientes')),
      );
      expect(_fakeConnection.executed, ['BEGIN', 'ROLLBACK', 'ROLLBACK']);
    });

    test('WB-PGC-04 el pago exacto de A sale del bucle y deja B intacta',
        () async {
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5)).thenAnswer(
          (_) async => [_venta(10, total: 50), _venta(11, total: 30)]);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await pagoService.registrarPagoCliente(5, 50, 1);
      final updates = _fakeConnection.executed
          .where((sql) => sql.startsWith('UPDATE ventas'))
          .toList();
      final inserts = _fakeConnection.executed
          .where((sql) => sql.startsWith('INSERT INTO recibos'))
          .toList();
      expect(updates, hasLength(1));
      expect(inserts, hasLength(1));
      expect(_fakeConnection.parameters,
          contains(equals({'estado': 'COMPLETADA', 'id': 10})));
      expect(_fakeConnection.parameters,
          contains(equals({'id_venta': 10, 'id_usuario': 1, 'monto': 50.0})));
    });

    test('WB-PGC-05 pago parcial incrementa cancelado sin completar venta',
        () async {
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => [_venta(10, total: 50)]);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await pagoService.registrarPagoCliente(5, 20, 1);
      expect(
          _fakeConnection.executed.where((sql) =>
              sql.contains('monto_cancelado = monto_cancelado + @monto')),
          hasLength(1));
      expect(
          _fakeConnection.executed
              .where((sql) => sql.contains('monto_cancelado = monto_total')),
          isEmpty);
      expect(_fakeConnection.parameters,
          contains(equals({'monto': 20.0, 'id': 10})));
      expect(_fakeConnection.parameters,
          contains(equals({'id_venta': 10, 'id_usuario': 1, 'monto': 20.0})));
    });

    test('WB-PGC-06 distribuye saldo entre pago completo y parcial', () async {
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5)).thenAnswer(
          (_) async => [_venta(10, total: 50), _venta(11, total: 30)]);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await pagoService.registrarPagoCliente(5, 70, 1);
      expect(
          _fakeConnection.executed
              .where((sql) => sql.startsWith('INSERT INTO recibos')),
          hasLength(2));
      expect(_fakeConnection.parameters,
          contains(equals({'id_venta': 10, 'id_usuario': 1, 'monto': 50.0})));
      expect(_fakeConnection.parameters,
          contains(equals({'id_venta': 11, 'id_usuario': 1, 'monto': 20.0})));
      expect(
          _fakeConnection.executed.where((sql) =>
              sql.contains('monto_cancelado = monto_cancelado + @monto')),
          hasLength(1));
    });

    test('WB-PGC-07 venta sin pendiente se omite y la siguiente se paga',
        () async {
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => [
                _venta(10, total: 50, cancelado: 50),
                _venta(11, total: 30),
              ]);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await pagoService.registrarPagoCliente(5, 30, 1);
      expect(
          _fakeConnection.executed
              .where((sql) => sql.startsWith('UPDATE ventas')),
          hasLength(1));
      expect(
          _fakeConnection.executed
              .where((sql) => sql.startsWith('INSERT INTO recibos')),
          hasLength(1));
      expect(_fakeConnection.parameters,
          contains(equals({'estado': 'COMPLETADA', 'id': 11})));
      expect(_fakeConnection.parameters,
          isNot(contains(equals({'estado': 'COMPLETADA', 'id': 10}))));
    });

    test('WB-PGC-08 exceso sobre saldo hace commit e ignora sobrante',
        () async {
      // Hallazgo H-03: el servicio confirma sin registrar los 30 sobrantes.
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => [_venta(10, total: 50)]);
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await expectLater(pagoService.registrarPagoCliente(5, 80, 1), completes);
      expect(_fakeConnection.executed.last, 'COMMIT');
      expect(
          _fakeConnection.executed
              .where((sql) => sql.startsWith('INSERT INTO recibos')),
          hasLength(1));
      expect(_fakeConnection.parameters,
          contains(equals({'id_venta': 10, 'id_usuario': 1, 'monto': 50.0})));
    });

    test('WB-PGC-09 fallo genérico en UPDATE revierte y se traduce', () async {
      _fakeConnection.failOnUpdate = true;
      when(mockClienteRepository.obtenerClientePorId(5))
          .thenAnswer((_) async => _cliente());
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => [_venta(10, total: 50)]);

      await expectLater(
        pagoService.registrarPagoCliente(5, 20, 1),
        throwsA(isA<BusinessException>().having((e) => e.mensaje, 'mensaje',
            contains('Error al procesar pago del cliente'))),
      );
      expect(_fakeConnection.executed, [
        'BEGIN',
        'UPDATE ventas SET monto_cancelado = monto_cancelado + @monto, actualizado_en = CURRENT_TIMESTAMP WHERE id_venta = @id',
        'ROLLBACK'
      ]);
      verify(mockDatasource.markTransaction(false)).called(1);
    });
  });
}
