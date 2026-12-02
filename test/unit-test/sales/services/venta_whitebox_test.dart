import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:iventi/shared/exceptions/BusinessException.dart';
import 'package:iventi/shared/exceptions/DatabaseException.dart';
import 'package:iventi/features/sales/services/VentaService.dart';
import 'package:iventi/features/sales/entities/VentaEntity.dart';
import 'package:iventi/features/sales/entities/DetalleVentaEntity.dart';
import 'package:iventi/features/sales/dtos/requests/CrearVentaRequest.dart';
import 'package:iventi/features/sales/enums/EstadoVenta.dart';
import 'package:iventi/features/inventory/entities/LoteEntity.dart';

import '../../../mocks_mocks.dart';

/// Conexion falsa que registra las sentencias ejecutadas por anularVenta y
/// permite resolver el SELECT id_producto de cada lote.
class _FakeConnection implements Connection {
  final List<String> executed = [];
  final List<Map<String, Object?>> parameters = [];
  final Map<int, int> productoPorLote = {};
  String? failOnPrefix;
  bool failOnSelect = false;

  @override
  Future<Result> execute(
    Object query, {
    Object? parameters,
    bool ignoreRows = false,
    QueryMode? queryMode,
    Duration? timeout,
  }) async {
    // Sql.named construye SqlImpl; su campo sql contiene la sentencia original.
    final sql =
        query is Sql ? (query as dynamic).sql as String : query.toString();
    executed.add(sql);
    final params = parameters is Map<String, Object?>
        ? Map<String, Object?>.from(parameters)
        : null;
    if (params != null) {
      this.parameters.add(params);
    }

    if (failOnPrefix != null && sql.startsWith(failOnPrefix!)) {
      throw Exception('fallo simulado en $failOnPrefix');
    }

    if (sql.startsWith('SELECT id_producto')) {
      if (failOnSelect) {
        throw Exception('fallo simulado en SELECT');
      }
      final idLote = params!['id_lote'] as int;
      final schema = ResultSchema([
        ResultSchemaColumn(
          typeOid: 23,
          type: Type.integer,
          columnName: 'id_producto',
        ),
      ]);
      return Result(
        rows: [
          ResultRow(
            values: [productoPorLote[idLote]],
            schema: schema,
          ),
        ],
        affectedRows: 1,
        schema: schema,
      );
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
late MockIProductoRepository mockProductoRepository;
late MockILoteRepository mockLoteRepository;
late MockIClienteRepository mockClienteRepository;
late _FakeConnection fakeConnection;
late VentaService ventaService;

LoteEntity crearLote({
  int idLote = 1,
  int idProducto = 1,
  int cantidadActual = 10,
}) =>
    LoteEntity(
      idLote: idLote,
      idProducto: idProducto,
      fechaCompra: DateTime(2026),
      fechaVencimiento: DateTime(2026, 12, 31),
      cantidadActual: cantidadActual,
      cantidadComprada: cantidadActual,
      cantidadPerdida: 0,
      precioCompra: 40,
      creadoEn: DateTime(2026),
    );

DetalleVentaRequest crearDetalle({
  int idProducto = 1,
  int idLote = 1,
  int cantidad = 2,
}) =>
    DetalleVentaRequest(
      idProducto: idProducto,
      idLote: idLote,
      cantidad: cantidad,
      precioUnitario: 50,
      subtotal: cantidad * 50,
      descuento: 0,
    );

CrearVentaRequest crearRequest({
  int idCliente = 1,
  List<DetalleVentaRequest>? detalles,
}) =>
    CrearVentaRequest(
      idCliente: idCliente,
      idUsuario: 1,
      montoTotal: 100,
      montoCancelado: 100,
      esCredito: false,
      detalles: detalles ?? [crearDetalle()],
    );

VentaEntity crearVenta({
  int? idCliente = 1,
  EstadoVenta estado = EstadoVenta.PENDIENTE,
}) =>
    VentaEntity(
      idVenta: 1,
      idCliente: idCliente,
      idUsuario: 1,
      vendidoEn: DateTime(2026),
      montoTotal: 100,
      montoCancelado: 100,
      estado: estado,
      esCredito: false,
      creadoEn: DateTime(2026),
    );

DetalleVentaEntity crearDetalleEntity({
  int idLote = 1,
  int cantidad = 2,
}) =>
    DetalleVentaEntity(
      idVenta: 1,
      idLote: idLote,
      cantidad: cantidad,
      precioUnitario: 50,
      subtotal: cantidad * 50,
      descuento: 0,
      creadoEn: DateTime(2026),
    );

void main() {
  setUp(() {
    mockDatasource = MockPostgresDatasource();
    mockVentaRepository = MockIVentaRepository();
    mockProductoRepository = MockIProductoRepository();
    mockLoteRepository = MockILoteRepository();
    mockClienteRepository = MockIClienteRepository();
    fakeConnection = _FakeConnection();
    ventaService = VentaService(
      mockDatasource,
      mockVentaRepository,
      mockProductoRepository,
      mockLoteRepository,
      mockClienteRepository,
    );
    when(mockDatasource.connection).thenAnswer((_) async => fakeConnection);
  });

  group('VentaService.crearVenta', () {
    test('WB-VEN-01 crea la venta y actualiza el estado deudor del cliente',
        () async {
      final request = crearRequest();
      final venta = crearVenta();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote(cantidadActual: 10));
      when(mockVentaRepository.crearVenta(request))
          .thenAnswer((_) async => venta);
      when(mockClienteRepository.actualizarEstadoDeudor(1))
          .thenAnswer((_) async {});

      final result = await ventaService.crearVenta(request);

      expect(result, same(venta));
      verify(mockLoteRepository.obtenerLotePorId(1, 1)).called(1);
      verify(mockVentaRepository.crearVenta(request)).called(1);
      verify(mockClienteRepository.actualizarEstadoDeudor(1)).called(1);
    });

    test('WB-VEN-02 lote inexistente lanza BusinessException', () async {
      final request = crearRequest();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => null);

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Lote 1 no encontrado',
        )),
      );
      verifyNever(mockVentaRepository.crearVenta(any));
      verifyNever(mockClienteRepository.actualizarEstadoDeudor(any));
    });

    test('WB-VEN-03 stock insuficiente no llega a crear la venta', () async {
      final request = crearRequest(
        detalles: [crearDetalle(cantidad: 5)],
      );
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote(cantidadActual: 4));

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          contains('Stock insuficiente en lote 1'),
        )),
      );
      verifyNever(mockVentaRepository.crearVenta(any));
    });

    test('WB-VEN-04 stock igual a la cantidad requerida es aceptado',
        () async {
      final request = crearRequest(
        detalles: [crearDetalle(cantidad: 2)],
      );
      final venta = crearVenta();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote(cantidadActual: 2));
      when(mockVentaRepository.crearVenta(request))
          .thenAnswer((_) async => venta);
      when(mockClienteRepository.actualizarEstadoDeudor(1))
          .thenAnswer((_) async {});

      expect(await ventaService.crearVenta(request), same(venta));
      verify(mockVentaRepository.crearVenta(request)).called(1);
    });

    test('WB-VEN-05 valida todos los detalles antes de persistir', () async {
      final request = crearRequest(
        detalles: [
          crearDetalle(idProducto: 1, idLote: 1, cantidad: 1),
          crearDetalle(idProducto: 2, idLote: 2, cantidad: 1),
        ],
      );
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote(idLote: 1, cantidadActual: 10));
      when(mockLoteRepository.obtenerLotePorId(2, 2))
          .thenAnswer((_) async => null);

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Lote 2 no encontrado',
        )),
      );
      verify(mockLoteRepository.obtenerLotePorId(1, 1)).called(1);
      verify(mockLoteRepository.obtenerLotePorId(2, 2)).called(1);
      verifyNever(mockVentaRepository.crearVenta(any));
    });

    test('WB-VEN-06 DatabaseException se traduce y no actualiza al cliente',
        () async {
      final request = crearRequest();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote());
      when(mockVentaRepository.crearVenta(request))
          .thenThrow(DatabaseException('conexion perdida'));

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al crear venta: conexion perdida',
        )),
      );
      verifyNever(mockClienteRepository.actualizarEstadoDeudor(any));
    });

    test('WB-VEN-07 rechaza una segunda venta mientras la primera sigue activa',
        () async {
      final request = crearRequest();
      final lotePendiente = Completer<LoteEntity?>();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) => lotePendiente.future);

      final primeraVenta = ventaService.crearVenta(request);

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Ya se está procesando una venta',
        )),
      );

      lotePendiente.complete(null);
      await expectLater(
        primeraVenta,
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Lote 1 no encontrado',
        )),
      );
      verify(mockLoteRepository.obtenerLotePorId(1, 1)).called(1);
    });

    test('WB-VEN-08 libera el candado tras un fallo y permite reintentar',
        () async {
      final request = crearRequest();
      final venta = crearVenta();
      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => null);

      await expectLater(
        ventaService.crearVenta(request),
        throwsA(isA<BusinessException>()),
      );

      when(mockLoteRepository.obtenerLotePorId(1, 1))
          .thenAnswer((_) async => crearLote());
      when(mockVentaRepository.crearVenta(request))
          .thenAnswer((_) async => venta);
      when(mockClienteRepository.actualizarEstadoDeudor(1))
          .thenAnswer((_) async {});

      expect(await ventaService.crearVenta(request), same(venta));
      verify(mockVentaRepository.crearVenta(request)).called(1);
    });
  });

  group('VentaService.anularVenta', () {
    test('WB-VEN-09 venta inexistente lanza BusinessException', () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => null);

      await expectLater(
        ventaService.anularVenta(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Venta no encontrada',
        )),
      );
      expect(fakeConnection.executed, isEmpty);
      verifyNever(mockVentaRepository.obtenerDetallesPorVenta(any));
    });

    test('WB-VEN-10 venta ya anulada se rechaza sin abrir transaccion',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(1)).thenAnswer(
        (_) async => crearVenta(estado: EstadoVenta.ANULADA),
      );

      await expectLater(
        ventaService.anularVenta(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'La venta ya esta anulada',
        )),
      );
      expect(fakeConnection.executed, isEmpty);
    });

    test('WB-VEN-11 restaura lotes, stock de productos y estado deudor',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => crearVenta(idCliente: 5));
      when(mockVentaRepository.obtenerDetallesPorVenta(1)).thenAnswer(
        (_) async => [
          crearDetalleEntity(idLote: 101, cantidad: 2),
          crearDetalleEntity(idLote: 102, cantidad: 3),
        ],
      );
      fakeConnection.productoPorLote.addAll({101: 201, 102: 202});
      when(mockClienteRepository.actualizarEstadoDeudor(5))
          .thenAnswer((_) async {});

      await ventaService.anularVenta(1);

      expect(fakeConnection.executed, [
        'BEGIN',
        'UPDATE lotes SET cantidad_actual = cantidad_actual + @cantidad, '
            'actualizado_en = CURRENT_TIMESTAMP WHERE id_lote = @id_lote',
        'SELECT id_producto FROM lotes WHERE id_lote = @id_lote',
        'UPDATE lotes SET cantidad_actual = cantidad_actual + @cantidad, '
            'actualizado_en = CURRENT_TIMESTAMP WHERE id_lote = @id_lote',
        'SELECT id_producto FROM lotes WHERE id_lote = @id_lote',
        'UPDATE ventas SET estado = @estado, actualizado_en = CURRENT_TIMESTAMP WHERE id_venta = @id',
        'COMMIT',
      ]);
      expect(fakeConnection.parameters,
          contains(equals({'cantidad': 2, 'id_lote': 101})));
      expect(fakeConnection.parameters,
          contains(equals({'cantidad': 3, 'id_lote': 102})));
      expect(fakeConnection.parameters,
          contains(equals({'estado': 'ANULADA', 'id': 1})));
      verify(mockProductoRepository.actualizarStockActual(201)).called(1);
      verify(mockProductoRepository.actualizarStockActual(202)).called(1);
      verify(mockClienteRepository.actualizarEstadoDeudor(5)).called(1);
      verify(mockDatasource.markTransaction(true)).called(1);
      verify(mockDatasource.markTransaction(false)).called(1);
    });

    test('WB-VEN-12 venta ocasional hace COMMIT sin actualizar deudor',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => crearVenta(idCliente: null));
      when(mockVentaRepository.obtenerDetallesPorVenta(1))
          .thenAnswer((_) async => [crearDetalleEntity()]);
      fakeConnection.productoPorLote[1] = 10;

      await ventaService.anularVenta(1);

      expect(fakeConnection.executed.last, 'COMMIT');
      verify(mockProductoRepository.actualizarStockActual(10)).called(1);
      verifyNever(mockClienteRepository.actualizarEstadoDeudor(any));
    });

    test('WB-VEN-13 BusinessException dentro de la transaccion hace ROLLBACK',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => crearVenta());
      when(mockVentaRepository.obtenerDetallesPorVenta(1))
          .thenAnswer((_) async => [crearDetalleEntity()]);
      fakeConnection.productoPorLote[1] = 10;
      when(mockProductoRepository.actualizarStockActual(10))
          .thenThrow(BusinessException('producto invalido'));

      await expectLater(
        ventaService.anularVenta(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'producto invalido',
        )),
      );
      expect(fakeConnection.executed.last, 'ROLLBACK');
      expect(fakeConnection.executed, isNot(contains('COMMIT')));
      verify(mockDatasource.markTransaction(false)).called(1);
      verifyNever(mockClienteRepository.actualizarEstadoDeudor(any));
    });

    test('WB-VEN-14 error generico en la transaccion se revierte y se traduce',
        () async {
      // Hallazgo: la DatabaseException interna vuelve a envolverse en el catch externo.
      fakeConnection.failOnPrefix = 'UPDATE ventas';
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => crearVenta());
      when(mockVentaRepository.obtenerDetallesPorVenta(1))
          .thenAnswer((_) async => [crearDetalleEntity()]);
      fakeConnection.productoPorLote[1] = 10;

      await expectLater(
        ventaService.anularVenta(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          startsWith('Error al anular venta: Error al anular venta:'),
        )),
      );
      expect(fakeConnection.executed.last, 'ROLLBACK');
      expect(fakeConnection.executed, isNot(contains('COMMIT')));
      verify(mockDatasource.markTransaction(false)).called(1);
    });
  });

  group('VentaService consultas de lectura', () {
    test('WB-VEN-15 las consultas delegan y propagan sus parametros', () async {
      final venta = crearVenta();
      final detalle = crearDetalleEntity();
      final inicio = DateTime(2026, 1, 1);
      final fin = DateTime(2026, 12, 31);
      when(mockVentaRepository.obtenerVentaPorId(1))
          .thenAnswer((_) async => venta);
      when(mockVentaRepository.obtenerVentaPorId(999))
          .thenAnswer((_) async => null);
      when(mockVentaRepository.obtenerVentasPorFiltros(
        limite: anyNamed('limite'),
        offset: anyNamed('offset'),
        esAlContado: anyNamed('esAlContado'),
        fechaInicio: anyNamed('fechaInicio'),
        fechaFinal: anyNamed('fechaFinal'),
      )).thenAnswer((_) async => [venta]);
      when(mockVentaRepository.obtenerVentasDeCliente(5))
          .thenAnswer((_) async => [venta]);
      when(mockVentaRepository.obtenerVentasPorFechas(inicio, fin))
          .thenAnswer((_) async => [venta]);
      when(mockVentaRepository.obtenerDetallesPorVenta(1))
          .thenAnswer((_) async => [detalle]);
      when(mockVentaRepository.obtenerCantidadVendidaPorLote(7))
          .thenAnswer((_) async => 7);

      expect(await ventaService.obtenerVentaPorId(1), same(venta));
      expect(await ventaService.obtenerVentaPorId(999), isNull);
      verify(mockVentaRepository.obtenerVentaPorId(1)).called(1);
      verify(mockVentaRepository.obtenerVentaPorId(999)).called(1);
      expect(await ventaService.obtenerVentasFiltradas(
        limite: 10,
        offset: 20,
        esAlContado: true,
        fechaInicio: inicio,
        fechaFinal: fin,
      ), equals([venta]));
      verify(mockVentaRepository.obtenerVentasPorFiltros(
        limite: 10,
        offset: 20,
        esAlContado: true,
        fechaInicio: inicio,
        fechaFinal: fin,
      )).called(1);
      expect(await ventaService.obtenerVentasDeCliente(5), equals([venta]));
      expect(
        await ventaService.obtenerVentasPorFechas(inicio, fin),
        equals([venta]),
      );
      expect(await ventaService.obtenerDetallesDeVenta(1), equals([detalle]));
      expect(await ventaService.obtenerCantidadVendidaPorLote(7), 7);
    });

    test('WB-VEN-16 DatabaseException se traduce en las consultas de lectura',
        () async {
      when(mockVentaRepository.obtenerVentaPorId(any))
          .thenThrow(DatabaseException('BD caida'));
      when(mockVentaRepository.obtenerVentasPorFiltros(
        limite: anyNamed('limite'),
        offset: anyNamed('offset'),
        esAlContado: anyNamed('esAlContado'),
        fechaInicio: anyNamed('fechaInicio'),
        fechaFinal: anyNamed('fechaFinal'),
      )).thenThrow(DatabaseException('BD caida'));
      when(mockVentaRepository.obtenerVentasDeCliente(any))
          .thenThrow(DatabaseException('BD caida'));
      when(mockVentaRepository.obtenerVentasPorFechas(any, any))
          .thenThrow(DatabaseException('BD caida'));
      when(mockVentaRepository.obtenerDetallesPorVenta(any))
          .thenThrow(DatabaseException('BD caida'));
      when(mockVentaRepository.obtenerCantidadVendidaPorLote(any))
          .thenThrow(DatabaseException('BD caida'));

      await expectLater(
        ventaService.obtenerVentaPorId(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al obtener venta: BD caida',
        )),
      );
      await expectLater(
        ventaService.obtenerVentasFiltradas(limite: 10, offset: 0),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al filtrar ventas: BD caida',
        )),
      );
      await expectLater(
        ventaService.obtenerVentasDeCliente(5),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al obtener ventas del cliente: BD caida',
        )),
      );
      await expectLater(
        ventaService.obtenerVentasPorFechas(
          DateTime(2026, 1, 1),
          DateTime(2026, 12, 31),
        ),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al obtener ventas por fechas: BD caida',
        )),
      );
      await expectLater(
        ventaService.obtenerDetallesDeVenta(1),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al obtener detalles de venta: BD caida',
        )),
      );
      await expectLater(
        ventaService.obtenerCantidadVendidaPorLote(7),
        throwsA(isA<BusinessException>().having(
          (exception) => exception.mensaje,
          'mensaje',
          'Error al obtener cantidad vendida: BD caida',
        )),
      );
    });
  });
}
