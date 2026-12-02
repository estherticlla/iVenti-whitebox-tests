// Confirmación de los hallazgos H-01 a H-06 del documento
// "iVenti – Pruebas de Caja Blanca" (sección 7).
//
// Cada test reproduce el caso indicado en el documento y verifica el
// comportamiento REAL del código. Un test en verde significa que el
// hallazgo se CONFIRMA (el código se comporta como se describió).
// No se modifica nada de lib/.

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:iventi/shared/exceptions/BusinessException.dart';
import 'package:iventi/shared/exceptions/DatabaseException.dart';
import 'package:iventi/shared/exceptions/ValidationException.dart';
import 'package:iventi/shared/utils/PinEncryptor.dart';
import 'package:iventi/features/auth/entities/UsuarioEntity.dart';
import 'package:iventi/features/auth/enums/TipoRol.dart';
import 'package:iventi/features/auth/services/AuthService.dart';
import 'package:iventi/features/clients/entities/ClienteEntity.dart';
import 'package:iventi/features/inventory/entities/LoteEntity.dart';
import 'package:iventi/features/sales/dtos/requests/CrearVentaRequest.dart';
import 'package:iventi/features/sales/entities/ReciboEntity.dart';
import 'package:iventi/features/sales/entities/VentaEntity.dart';
import 'package:iventi/features/sales/enums/EstadoVenta.dart';
import 'package:iventi/features/sales/services/PagoService.dart';
import 'package:iventi/features/sales/services/VentaService.dart';

import '../mocks_mocks.dart';

/// Conexión falsa que registra cada sentencia y sus parámetros.
class _RecordingConnection implements Connection {
  final List<String> executed = [];
  final List<Map<String, dynamic>?> params = [];

  @override
  Future<Result> execute(Object query,
      {Object? parameters,
      bool ignoreRows = false,
      QueryMode? queryMode,
      Duration? timeout}) async {
    executed.add(query is String ? query : 'SQL');
    params.add(parameters is Map<String, dynamic> ? parameters : null);
    return Result(rows: [], affectedRows: 0, schema: ResultSchema([]));
  }

  int count(String sentencia) => executed.where((q) => q == sentencia).length;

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
  Future<void> close({bool force = false}) => Future.value();
  @override
  bool get isOpen => true;
  @override
  Future<void> get closed => Future.value();
  @override
  ConnectionInfo get info => throw UnimplementedError();
  @override
  Channels get channels => throw UnimplementedError();
}

VentaEntity _venta({
  int id = 1,
  double total = 100,
  double cancelado = 0,
  int? idCliente,
  EstadoVenta estado = EstadoVenta.PENDIENTE,
}) =>
    VentaEntity(
      idVenta: id,
      idCliente: idCliente,
      idUsuario: 1,
      montoTotal: total,
      montoCancelado: cancelado,
      estado: estado,
      esCredito: true,
      vendidoEn: DateTime(2026, 1, 1),
      creadoEn: DateTime(2026, 1, 1),
    );

LoteEntity _lote({int id = 3, int stock = 10}) => LoteEntity(
      idLote: id,
      idProducto: 1,
      fechaCompra: DateTime(2026, 1, 1),
      fechaVencimiento: DateTime(2027, 1, 1),
      cantidadActual: stock,
      cantidadComprada: stock,
      cantidadPerdida: 0,
      precioCompra: 5,
      creadoEn: DateTime(2026, 1, 1),
    );

DetalleVentaRequest _detalle({int lote = 3, int cantidad = 1}) =>
    DetalleVentaRequest(
      idProducto: 1,
      idLote: lote,
      cantidad: cantidad,
      precioUnitario: 10,
      subtotal: 10.0 * cantidad,
      descuento: 0,
    );

void main() {
  late MockPostgresDatasource datasource;
  late MockIVentaRepository ventaRepo;
  late MockIReciboRepository reciboRepo;
  late MockIClienteRepository clienteRepo;
  late MockIProductoRepository productoRepo;
  late MockILoteRepository loteRepo;
  late MockIUsuarioRepository usuarioRepo;
  late _RecordingConnection conexion;

  setUpAll(() async {
    await dotenv.load(fileName: '.env.test');
  });

  setUp(() {
    datasource = MockPostgresDatasource();
    ventaRepo = MockIVentaRepository();
    reciboRepo = MockIReciboRepository();
    clienteRepo = MockIClienteRepository();
    productoRepo = MockIProductoRepository();
    loteRepo = MockILoteRepository();
    usuarioRepo = MockIUsuarioRepository();
    conexion = _RecordingConnection();
    when(datasource.connection).thenAnswer((_) async => conexion);
  });

  PagoService pagoService() =>
      PagoService(datasource, ventaRepo, reciboRepo, clienteRepo);
  VentaService ventaService() =>
      VentaService(datasource, ventaRepo, productoRepo, loteRepo, clienteRepo);

  // ---------------------------------------------------------------------
  group('H-01 · PagoService.registrarPago (WB-PAG-09)', () {
    test(
        'si actualizarEstadoDeudor falla después del COMMIT, se ejecuta un '
        'ROLLBACK tardío y el pago ya confirmado se informa como fallido',
        () async {
      final recibo = ReciboEntity(
        idRecibo: 10,
        idVenta: 1,
        idUsuario: 1,
        montoCancelado: 60,
        pagadoEn: DateTime(2026, 1, 1),
        creadoEn: DateTime(2026, 1, 1),
      );
      when(ventaRepo.obtenerVentaPorId(1)).thenAnswer(
          (_) async => _venta(total: 100, cancelado: 40, idCliente: 5));
      when(ventaRepo.actualizarMontoCanceladoVenta(1, 60))
          .thenAnswer((_) async {});
      when(reciboRepo.crearReciboConRequest(any))
          .thenAnswer((_) async => recibo);
      when(clienteRepo.actualizarEstadoDeudor(5))
          .thenThrow(DatabaseException('timeout'));

      await expectLater(
        pagoService().registrarPago(1, 60, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', contains('Error al registrar pago'))),
      );

      // El recibo SÍ se creó y se hizo COMMIT...
      verify(reciboRepo.crearReciboConRequest(any)).called(1);
      expect(conexion.executed, ['BEGIN', 'COMMIT', 'ROLLBACK']);
      // ...y aun así el usuario recibe un error (ROLLBACK posterior al COMMIT).
      expect(conexion.executed.indexOf('ROLLBACK'),
          greaterThan(conexion.executed.indexOf('COMMIT')));
    });
  });

  // ---------------------------------------------------------------------
  group('H-02 · VentaService.crearVenta (WB-VEN-08)', () {
    test(
        'dos detalles del mismo lote (6 + 6) con stock 10 pasan la '
        'validación y se crea la venta', () async {
      when(loteRepo.obtenerLotePorId(1, 3))
          .thenAnswer((_) async => _lote(id: 3, stock: 10));
      final request = CrearVentaRequest(
        idCliente: 1,
        idUsuario: 1,
        montoTotal: 120,
        montoCancelado: 120,
        esCredito: false,
        detalles: [_detalle(cantidad: 6), _detalle(cantidad: 6)],
      );
      when(ventaRepo.crearVenta(request))
          .thenAnswer((_) async => _venta(total: 120, cancelado: 120));
      when(clienteRepo.actualizarEstadoDeudor(1)).thenAnswer((_) async {});

      final venta = await ventaService().crearVenta(request);

      expect(venta, isNotNull);
      // 12 unidades pedidas > 10 en stock y NO se rechazó.
      verify(ventaRepo.crearVenta(request)).called(1);
      verify(loteRepo.obtenerLotePorId(1, 3)).called(2);
    });
  });

  // ---------------------------------------------------------------------
  group('H-03 · PagoService.registrarPagoCliente (WB-PGC-08)', () {
    test(
        'monto 80 con deuda total 50: COMMIT sin error y los 30 sobrantes '
        'no se registran ni se informan', () async {
      when(clienteRepo.obtenerClientePorId(7)).thenAnswer((_) async =>
          ClienteEntity(idCliente: 7, nombres: 'Ana', creadoEn: DateTime(2026)));
      when(ventaRepo.obtenerVentasDeCliente(7))
          .thenAnswer((_) async => [_venta(id: 1, total: 50, cancelado: 0)]);
      when(clienteRepo.actualizarEstadoDeudor(7)).thenAnswer((_) async {});

      await pagoService().registrarPagoCliente(7, 80, 1);

      expect(conexion.count('COMMIT'), 1);
      expect(conexion.count('ROLLBACK'), 0);
      // Solo se insertó un recibo, por 50 (no por 80).
      final montosRecibo = conexion.params
          .where((p) => p != null && p.containsKey('id_usuario'))
          .map((p) => p!['monto'])
          .toList();
      expect(montosRecibo, [50.0]);
    });

    test('contraste: registrarPago sí rechaza el excedente', () async {
      when(ventaRepo.obtenerVentaPorId(1))
          .thenAnswer((_) async => _venta(total: 50, cancelado: 0));
      await expectLater(
        pagoService().registrarPago(1, 80, 1),
        throwsA(isA<BusinessException>().having(
            (e) => e.mensaje, 'mensaje', contains('excede el saldo'))),
      );
    });
  });

  // ---------------------------------------------------------------------
  group('H-04 · VentaService.crearVenta (WB-VEN-03) — DESCARTADO', () {
    test(
        'no se puede construir un CrearVentaRequest con detalles vacíos: '
        'el DTO lanza ValidationException antes de llegar al servicio', () {
      expect(
        () => CrearVentaRequest(
          idCliente: 1,
          idUsuario: 1,
          montoTotal: 0,
          montoCancelado: 0,
          esCredito: false,
          detalles: const [],
        ),
        throwsA(isA<ValidationException>().having((e) => e.mensaje, 'mensaje',
            contains('al menos un detalle'))),
      );
    });

    test(
        'observación extra: idCliente es obligatorio en el DTO, por lo que la '
        'salida F de D5 (idCliente == null) es inalcanzable', () {
      expect(
        () => CrearVentaRequest(
          idUsuario: 1,
          montoTotal: 10,
          montoCancelado: 10,
          detalles: [_detalle()],
        ),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  // ---------------------------------------------------------------------
  group('H-05 · AuthService.cambiarPin / recuperarPin (WB-PIN-05, WB-REC-03)',
      () {
    late AuthService auth;
    setUp(() {
      auth = AuthService(usuarioRepo);
      when(usuarioRepo.obtenerUsuarioPorId(1)).thenAnswer((_) async =>
          UsuarioEntity(
            idUsuario: 1,
            rol: TipoRol.values.first,
            nombre: 'Test',
            email: 'test@iventi.test',
            pin: PinEncryptor.hash('123456'),
            esActivo: true,
            creadoEn: DateTime(2026),
          ));
      when(usuarioRepo.actualizarPIN(any, any)).thenAnswer((_) async {});
    });

    test('cambiarPin acepta «abcdef» aunque el mensaje exige 6 dígitos numéricos',
        () async {
      await auth.cambiarPin(1, '123456', 'abcdef');
      verify(usuarioRepo.actualizarPIN(1, PinEncryptor.hash('abcdef')))
          .called(1);
    });

    test('recuperarPin acepta «abcdef»', () async {
      await auth.recuperarPin(1, 'abcdef');
      verify(usuarioRepo.actualizarPIN(1, PinEncryptor.hash('abcdef')))
          .called(1);
    });
  });

  // ---------------------------------------------------------------------
  group('H-06 · PagoService.registrarPagoCliente (WB-PGC-03)', () {
    test(
        'cliente sin ventas: se ejecutan DOS ROLLBACK y markTransaction(false) '
        'dos veces', () async {
      when(clienteRepo.obtenerClientePorId(7)).thenAnswer((_) async =>
          ClienteEntity(idCliente: 7, nombres: 'Ana', creadoEn: DateTime(2026)));
      when(ventaRepo.obtenerVentasDeCliente(7)).thenAnswer((_) async => []);

      await expectLater(
        pagoService().registrarPagoCliente(7, 50, 1),
        throwsA(isA<BusinessException>().having((e) => e.mensaje, 'mensaje',
            contains('no tiene ventas pendientes'))),
      );

      expect(conexion.executed, ['BEGIN', 'ROLLBACK', 'ROLLBACK']);
      verify(datasource.markTransaction(false)).called(2);
    });
  });
}
