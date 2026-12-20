import 'package:flutter/material.dart';

/// T09a — Paleta del formulario de credencial (constantes).
///
/// La paleta vigente del preview (`0xFFFF5F42`, `0xFFE3DCDC`, `0xFF6EFF73`)
/// es DEUDA TEMPORAL: queda capturada aquí como constante para que la página
/// no dependa de literales repartidos. El contrato de diseño sigue siendo
/// acero azulado con naranja `#FF4D00`; cuando la paleta definitiva aterrice
/// en producción, estos valores son el único punto a migrar. No declarar la
/// paleta provisional como definitiva.
abstract final class FormPalette {
  /// Superficie principal (hoy: superficie del preview).
  static const background = Color(0xFFE3DCDC);

  /// Acción principal / Guardar local (hoy: botón del preview).
  static const primary = Color(0xFFFF5F42);

  /// Encabezado / app bar (hoy: header del preview).
  static const header = Color(0xFF6EFF73);

  /// Texto principal sobre la superficie.
  static const text = Color(0xFF263238);

  /// DEUDA (contrato de diseño): naranja objetivo `#FF4D00`.
  /// Se conserva como referencia; aún no es el color en uso.
  static const contractOrange = Color(0xFFFF4D00);

  /// Ámbar de campo dudoso (baja confianza OCR).
  static const amber = Color(0xFFFFB300);

  /// Naranja de punto de atención (teléfono / referente).
  static const attentionDot = Color(0xFFFF4D00);

  /// Derivado atenuado (fecha/estado de nacimiento desde CURP).
  static const derivedText = Color(0xFF78909C);
}
