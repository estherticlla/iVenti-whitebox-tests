import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:iventi/shared/exceptions/BusinessException.dart';
import 'package:iventi/shared/exceptions/DatabaseException.dart';
import 'package:iventi/shared/exceptions/ValidationException.dart';
import 'package:iventi/shared/utils/PinEncryptor.dart';
import 'package:iventi/features/auth/entities/UsuarioEntity.dart';
import 'package:iventi/features/auth/enums/TipoRol.dart';
import 'package:iventi/features/auth/services/AuthService.dart';

import '../mocks_mocks.dart';

final mockUsuarioRepository = MockIUsuarioRepository();

AuthService buildService() => AuthService(mockUsuarioRepository);

UsuarioEntity crearUsuario({
  int idUsuario = 1,
  String pinPlano = '123456',
}) =>
    UsuarioEntity(
      idUsuario: idUsuario,
      email: 'test@iventi.com',
      nombre: 'Usuario Prueba',
      pin: PinEncryptor.hash(pinPlano),
      rol: TipoRol.ADMINISTRADOR,
      creadoEn: DateTime(2026),
    );

void main() {
  setUpAll(() async {
    await dotenv.load(fileName: '.env.test');
  });

  setUp(() {
    reset(mockUsuarioRepository);
  });

  // 5.5 AuthService.cambiarPin (V(G) = 3)
  group('AuthService.cambiarPin', () {
    test('WB-PIN-01: pinNuevo con 5 dígitos lanza ValidationException sin consultar repositorio', () async {
      await expectLater(
        buildService().cambiarPin(1, '123456', '12345'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.mensaje,
            'mensaje',
            'PIN inválido',
          ),
        ),
      );

      verifyZeroInteractions(mockUsuarioRepository);
    });

    test('WB-PIN-02: pinNuevo con 7 dígitos lanza ValidationException sin consultar repositorio', () async {
      await expectLater(
        buildService().cambiarPin(1, '123456', '1234567'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.mensaje,
            'mensaje',
            'PIN inválido',
          ),
        ),
      );

      verifyZeroInteractions(mockUsuarioRepository);
    });

    test('WB-PIN-03: PIN actual incorrecto lanza BusinessException y no actualiza', () async {
      when(mockUsuarioRepository.obtenerUsuarioPorId(1))
          .thenAnswer((_) async => crearUsuario(idUsuario: 1, pinPlano: '123456'));

      await expectLater(
        buildService().cambiarPin(1, '000000', '654321'),
        throwsA(
          isA<BusinessException>().having(
            (e) => e.mensaje,
            'mensaje',
            'PIN incorrecto',
          ),
        ),
      );

      verify(mockUsuarioRepository.obtenerUsuarioPorId(1)).called(1);
      verifyNever(mockUsuarioRepository.actualizarPIN(any, any));
    });

    test('WB-PIN-04: PIN actual correcto actualiza con el hash del pinNuevo', () async {
      when(mockUsuarioRepository.obtenerUsuarioPorId(1))
          .thenAnswer((_) async => crearUsuario(idUsuario: 1, pinPlano: '123456'));
      when(mockUsuarioRepository.actualizarPIN(1, any)).thenAnswer((_) async {});

      await buildService().cambiarPin(1, '123456', '654321');

      verify(mockUsuarioRepository.obtenerUsuarioPorId(1)).called(1);
      verify(
        mockUsuarioRepository.actualizarPIN(1, PinEncryptor.hash('654321')),
      ).called(1);
    });

    test('WB-PIN-05: pinNuevo no numérico de 6 caracteres es aceptado por el servicio (H-05)', () async {
      when(mockUsuarioRepository.obtenerUsuarioPorId(1))
          .thenAnswer((_) async => crearUsuario(idUsuario: 1, pinPlano: '123456'));
      when(mockUsuarioRepository.actualizarPIN(1, any)).thenAnswer((_) async {});

      await buildService().cambiarPin(1, '123456', 'abcdef');

      verify(
        mockUsuarioRepository.actualizarPIN(1, PinEncryptor.hash('abcdef')),
      ).called(1);
    });

    test('WB-PIN-06: obtenerUsuarioPorId devuelve null lanza BusinessException Cuenta no encontrada', () async {
      when(mockUsuarioRepository.obtenerUsuarioPorId(99))
          .thenAnswer((_) async => null);

      await expectLater(
        buildService().cambiarPin(99, '123456', '654321'),
        throwsA(
          isA<BusinessException>().having(
            (e) => e.mensaje,
            'mensaje',
            'Cuenta no encontrada',
          ),
        ),
      );

      verifyNever(mockUsuarioRepository.actualizarPIN(any, any));
    });

    test('WB-PIN-07: actualizarPIN lanza DatabaseException se traduce a BusinessException Error de conexión', () async {
      when(mockUsuarioRepository.obtenerUsuarioPorId(1))
          .thenAnswer((_) async => crearUsuario(idUsuario: 1, pinPlano: '123456'));
      when(mockUsuarioRepository.actualizarPIN(1, any))
          .thenThrow(DatabaseException('Error BD'));

      await expectLater(
        buildService().cambiarPin(1, '123456', '654321'),
        throwsA(
          isA<BusinessException>().having(
            (e) => e.mensaje,
            'mensaje',
            'Error de conexión',
          ),
        ),
      );
    });
  });

  // 5.6 AuthService.recuperarPin (V(G) = 2)
  group('AuthService.recuperarPin', () {
    test('WB-REC-01: pinNuevo distinto de 6 dígitos lanza ValidationException sin consultar repositorio', () async {
      await expectLater(
        buildService().recuperarPin(1, '12345'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.mensaje,
            'mensaje',
            'PIN inválido',
          ),
        ),
      );

      verifyZeroInteractions(mockUsuarioRepository);
    });

    test('WB-REC-02: pinNuevo válido de 6 dígitos invoca actualizarPIN una vez', () async {
      when(mockUsuarioRepository.actualizarPIN(1, any)).thenAnswer((_) async {});

      await buildService().recuperarPin(1, '654321');

      verify(
        mockUsuarioRepository.actualizarPIN(1, PinEncryptor.hash('654321')),
      ).called(1);
    });

    test('WB-REC-03: pinNuevo no numérico de 6 caracteres es aceptado por el servicio (H-05)', () async {
      when(mockUsuarioRepository.actualizarPIN(1, any)).thenAnswer((_) async {});

      await buildService().recuperarPin(1, 'abcdef');

      verify(
        mockUsuarioRepository.actualizarPIN(1, PinEncryptor.hash('abcdef')),
      ).called(1);
    });

    test('WB-REC-04: actualizarPIN lanza DatabaseException se traduce a BusinessException Error de conexión', () async {
      when(mockUsuarioRepository.actualizarPIN(1, any))
          .thenThrow(DatabaseException('Error BD'));

      await expectLater(
        buildService().recuperarPin(1, '654321'),
        throwsA(
          isA<BusinessException>().having(
            (e) => e.mensaje,
            'mensaje',
            'Error de conexión',
          ),
        ),
      );
    });
  });
}