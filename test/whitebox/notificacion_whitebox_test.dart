import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:iventi/shared/exceptions/BusinessException.dart';
import 'package:iventi/shared/exceptions/DatabaseException.dart';
import 'package:iventi/features/notifications/services/NotificacionService.dart';
import 'package:iventi/features/notifications/entities/NotificacionEntity.dart';
import 'package:iventi/features/notifications/enums/TipoNotificacion.dart';
import 'package:iventi/features/notifications/dtos/requests/CrearNotificacionRequest.dart';
import 'package:iventi/features/inventory/entities/ProductoEntity.dart';
import 'package:iventi/features/inventory/entities/LoteEntity.dart';
import 'package:iventi/features/config/entities/ConfiguracionEntity.dart';

import '../mocks_mocks.dart';

final mockNotificacionRepository = MockINotificacionRepository();
final mockProductoRepository = MockIProductoRepository();
final mockLoteRepository = MockILoteRepository();
final mockConfiguracionRepository = MockIConfiguracionRepository();

NotificacionService buildService() => NotificacionService(
      mockNotificacionRepository,
      mockProductoRepository,
      mockLoteRepository,
      mockConfiguracionRepository,
    );

ProductoEntity crearProducto({
  required int id,
  required String nombre,
  required int stockActual,
  required int stockMinimo,
}) =>
    ProductoEntity(
      idProducto: id,
      idUnidad: 1,
      nombre: nombre,
      precio: 10,
      stockActual: stockActual,
      stockMinimo: stockMinimo,
      creadoEn: DateTime(2026),
    );

LoteEntity crearLote({required int idLote, required int idProducto}) =>
    LoteEntity(
      idLote: idLote,
      idProducto: idProducto,
      fechaCompra: DateTime(2026),
      fechaVencimiento: DateTime(2026, 12, 31),
      cantidadActual: 10,
      cantidadComprada: 10,
      cantidadPerdida: 0,
      precioCompra: 10,
      creadoEn: DateTime(2026),
    );

ConfiguracionEntity crearConfiguracion(String valor) => ConfiguracionEntity(
      idConfiguracion: 1,
      idUsuario: 1,
      clave: 'dias_vencimiento',
      valor: valor,
      creadoEn: DateTime(2026),
    );

NotificacionEntity crearNotificacionStub() => NotificacionEntity(
      idUsuario: 1,
      tipo: TipoNotificacion.STOCK_BAJO,
      titulo: 'Stub',
      contenido: 'Stub',
      creadoEn: DateTime(2026),
    );

void main() {
  setUp(() {
    reset(mockNotificacionRepository);
    reset(mockProductoRepository);
    reset(mockLoteRepository);
    reset(mockConfiguracionRepository);
  });

  group('NotificacionService.generarAlertasStock', () {
    test('WB-ALS-01: lista vacía no crea notificaciones', () async {
      when(mockProductoRepository.obtenerTodosLosProductos())
          .thenAnswer((_) async => []);

      await buildService().generarAlertasStock(1);

      verify(mockProductoRepository.obtenerTodosLosProductos()).called(1);
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALS-02: stock 0 genera STOCK_AGOTADO', () async {
      when(mockProductoRepository.obtenerTodosLosProductos()).thenAnswer(
        (_) async => [
          crearProducto(
            id: 11,
            nombre: 'Producto agotado',
            stockActual: 0,
            stockMinimo: 5,
          ),
        ],
      );
      when(mockNotificacionRepository.crearNotificacion(any))
          .thenAnswer((_) async => crearNotificacionStub());

      await buildService().generarAlertasStock(1);

      final verification =
          verify(mockNotificacionRepository.crearNotificacion(captureAny));
      final request = verification.captured.single as CrearNotificacionRequest;
      verification.called(1);
      expect(request.tipo, TipoNotificacion.STOCK_AGOTADO);
      expect(request.titulo, 'Stock agotado');
      expect(request.contenido, 'Producto agotado no tiene stock disponible');
      expect(request.idLote, isNull);
      expect(request.idProducto, 11);
    });

    test('WB-ALS-03: stock negativo genera STOCK_AGOTADO', () async {
      when(mockProductoRepository.obtenerTodosLosProductos()).thenAnswer(
        (_) async => [
          crearProducto(
            id: 12,
            nombre: 'Producto negativo',
            stockActual: -1,
            stockMinimo: 5,
          ),
        ],
      );
      when(mockNotificacionRepository.crearNotificacion(any))
          .thenAnswer((_) async => crearNotificacionStub());

      await buildService().generarAlertasStock(1);

      final verification =
          verify(mockNotificacionRepository.crearNotificacion(captureAny));
      final request = verification.captured.single as CrearNotificacionRequest;
      verification.called(1);
      expect(request.tipo, TipoNotificacion.STOCK_AGOTADO);
      expect(request.titulo, 'Stock agotado');
      expect(request.contenido, 'Producto negativo no tiene stock disponible');
      expect(request.idLote, isNull);
      expect(request.idProducto, 12);
    });

    test('WB-ALS-04: stock igual al mínimo genera STOCK_BAJO', () async {
      when(mockProductoRepository.obtenerTodosLosProductos()).thenAnswer(
        (_) async => [
          crearProducto(
            id: 13,
            nombre: 'Producto al mínimo',
            stockActual: 5,
            stockMinimo: 5,
          ),
        ],
      );
      when(mockNotificacionRepository.crearNotificacion(any))
          .thenAnswer((_) async => crearNotificacionStub());

      await buildService().generarAlertasStock(1);

      final verification =
          verify(mockNotificacionRepository.crearNotificacion(captureAny));
      final request = verification.captured.single as CrearNotificacionRequest;
      verification.called(1);
      expect(request.tipo, TipoNotificacion.STOCK_BAJO);
      expect(request.titulo, 'Stock bajo');
      expect(request.contenido, 'Producto al mínimo tiene solo 5 unidades');
      expect(request.idLote, isNull);
      expect(request.idProducto, 13);
    });

    test('WB-ALS-05: stock superior al mínimo no genera notificación',
        () async {
      when(mockProductoRepository.obtenerTodosLosProductos()).thenAnswer(
        (_) async => [
          crearProducto(
            id: 14,
            nombre: 'Producto normal',
            stockActual: 6,
            stockMinimo: 5,
          ),
        ],
      );

      await buildService().generarAlertasStock(1);

      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALS-06: agotado y bajo generan notificaciones en ese orden',
        () async {
      when(mockProductoRepository.obtenerTodosLosProductos()).thenAnswer(
        (_) async => [
          crearProducto(
            id: 15,
            nombre: 'Agotado',
            stockActual: 0,
            stockMinimo: 5,
          ),
          crearProducto(
            id: 16,
            nombre: 'Bajo',
            stockActual: 3,
            stockMinimo: 5,
          ),
          crearProducto(
            id: 17,
            nombre: 'Normal',
            stockActual: 6,
            stockMinimo: 5,
          ),
        ],
      );
      when(mockNotificacionRepository.crearNotificacion(any))
          .thenAnswer((_) async => crearNotificacionStub());

      await buildService().generarAlertasStock(1);

      final verification =
          verify(mockNotificacionRepository.crearNotificacion(captureAny));
      final requests = verification.captured.cast<CrearNotificacionRequest>();
      verification.called(2);
      expect(requests, hasLength(2));
      expect(
        requests.map((request) => request.tipo).toList(),
        [TipoNotificacion.STOCK_AGOTADO, TipoNotificacion.STOCK_BAJO],
      );
      expect(requests.map((request) => request.idProducto).toList(), [15, 16]);
      expect(requests.map((request) => request.idLote).toList(), [null, null]);
    });

    test('WB-ALS-07: DatabaseException se convierte en BusinessException',
        () async {
      when(mockProductoRepository.obtenerTodosLosProductos())
          .thenThrow(DatabaseException('Error BD'));

      await expectLater(
        buildService().generarAlertasStock(1),
        throwsA(
          isA<BusinessException>().having(
            (exception) => exception.mensaje,
            'mensaje',
            'Error al generar alertas de stock: Error BD',
          ),
        ),
      );
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });
  });

  group('NotificacionService.generarAlertasVencimiento', () {
    test('WB-ALV-01: configuración null consulta vencimientos a 8 días',
        () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => null);
      when(mockLoteRepository.obtenerLotesProximosAVencer(8))
          .thenAnswer((_) async => []);

      await buildService().generarAlertasVencimiento(1);

      verify(mockLoteRepository.obtenerLotesProximosAVencer(8)).called(1);
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALV-02: configuración 15 consulta vencimientos a 15 días',
        () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => crearConfiguracion('15'));
      when(mockLoteRepository.obtenerLotesProximosAVencer(15))
          .thenAnswer((_) async => []);

      await buildService().generarAlertasVencimiento(1);

      verify(mockLoteRepository.obtenerLotesProximosAVencer(15)).called(1);
      verifyNever(mockLoteRepository.obtenerLotesProximosAVencer(8));
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALV-03: configuración inválida consulta vencimientos a 8 días',
        () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => crearConfiguracion('abc'));
      when(mockLoteRepository.obtenerLotesProximosAVencer(8))
          .thenAnswer((_) async => []);

      await buildService().generarAlertasVencimiento(1);

      verify(mockLoteRepository.obtenerLotesProximosAVencer(8)).called(1);
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALV-04: lista de lotes vacía no crea notificaciones', () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => crearConfiguracion('15'));
      when(mockLoteRepository.obtenerLotesProximosAVencer(15))
          .thenAnswer((_) async => []);

      await buildService().generarAlertasVencimiento(1);

      verify(mockLoteRepository.obtenerLotesProximosAVencer(15)).called(1);
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });

    test('WB-ALV-05: cada lote genera PROXIMO_VENCER con sus identificadores',
        () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => crearConfiguracion('15'));
      when(mockLoteRepository.obtenerLotesProximosAVencer(15)).thenAnswer(
        (_) async => [
          crearLote(idLote: 101, idProducto: 201),
          crearLote(idLote: 102, idProducto: 202),
        ],
      );
      when(mockNotificacionRepository.crearNotificacion(any))
          .thenAnswer((_) async => crearNotificacionStub());

      await buildService().generarAlertasVencimiento(1);

      final verification =
          verify(mockNotificacionRepository.crearNotificacion(captureAny));
      final requests = verification.captured.cast<CrearNotificacionRequest>();
      verification.called(2);
      expect(requests, hasLength(2));
      expect(
        requests.map((request) => request.tipo).toList(),
        [TipoNotificacion.PROXIMO_VENCER, TipoNotificacion.PROXIMO_VENCER],
      );
      expect(
        requests.map((request) => request.titulo).toList(),
        ['Proximo a vencer', 'Proximo a vencer'],
      );
      expect(
        requests.map((request) => request.contenido).toList(),
        [
          'Lote 101 del producto 201 vence pronto',
          'Lote 102 del producto 202 vence pronto',
        ],
      );
      expect(requests.map((request) => request.idLote).toList(), [101, 102]);
      expect(
        requests.map((request) => request.idProducto).toList(),
        [201, 202],
      );
    });

    test('WB-ALV-06: DatabaseException se convierte en BusinessException',
        () async {
      when(mockConfiguracionRepository.obtenerConfiguracion(
        1,
        'dias_vencimiento',
      )).thenAnswer((_) async => crearConfiguracion('15'));
      when(mockLoteRepository.obtenerLotesProximosAVencer(15))
          .thenThrow(DatabaseException('Error BD'));

      await expectLater(
        buildService().generarAlertasVencimiento(1),
        throwsA(
          isA<BusinessException>().having(
            (exception) => exception.mensaje,
            'mensaje',
            'Error al generar alertas de vencimiento: Error BD',
          ),
        ),
      );
      verifyNever(mockNotificacionRepository.crearNotificacion(any));
    });
  });
}
