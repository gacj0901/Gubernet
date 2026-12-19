enum SyncStatus { pending, sending, sent, conflict, failed, deletedLocal }

enum Vinculo { simpatizante, afiliado, comite }

enum OrigenCaptura { credencial, fotocopia, galeria }

enum EstadoRegistro {
  listo,
  revisar,
  pendiente;

  String get code => name.toUpperCase();

  static EstadoRegistro fromCode(String code) =>
      EstadoRegistro.values.firstWhere(
        (value) => value.code == code,
        orElse: () => throw FormatException('Estado IDC no reconocido: $code'),
      );
}

enum MotivoRevision {
  sinDeteccion,
  esquinasManuales,
  ocrBajaConfianza,
  curpInvalida,
  claveElectorInvalida,
  seccionInvalida,
  cpInvalido,
  telefonoInvalido,
  telefonoManuscrito,
  faltaReverso,
  frenteReversoDudoso,
  duplicadoPosible;

  String get code => switch (this) {
        MotivoRevision.sinDeteccion => 'SIN_DETECCION',
        MotivoRevision.esquinasManuales => 'ESQUINAS_MANUALES',
        MotivoRevision.ocrBajaConfianza => 'OCR_BAJA_CONFIANZA',
        MotivoRevision.curpInvalida => 'CURP_INVALIDA',
        MotivoRevision.claveElectorInvalida => 'CLAVE_ELECTOR_INVALIDA',
        MotivoRevision.seccionInvalida => 'SECCION_INVALIDA',
        MotivoRevision.cpInvalido => 'CP_INVALIDO',
        MotivoRevision.telefonoInvalido => 'TELEFONO_INVALIDO',
        MotivoRevision.telefonoManuscrito => 'TELEFONO_MANUSCRITO',
        MotivoRevision.faltaReverso => 'FALTA_REVERSO',
        MotivoRevision.frenteReversoDudoso => 'FRENTE_REVERSO_DUDOSO',
        MotivoRevision.duplicadoPosible => 'DUPLICADO_POSIBLE',
      };

  static MotivoRevision fromCode(String code) =>
      MotivoRevision.values.firstWhere(
        (value) => value.code == code,
        orElse: () => throw FormatException('Motivo IDC no reconocido: $code'),
      );
}

T _enumFromName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  return values.firstWhere(
    (value) => value.name == name,
    orElse: () => throw FormatException('Valor de enum no reconocido: $name'),
  );
}

List<MotivoRevision> _motivosFromJson(Object? value) {
  if (value == null) return const [];
  if (value is! List) {
    throw const FormatException('motivos_revision debe ser una lista.');
  }
  return value.map((motivo) {
    if (motivo is! String) {
      throw const FormatException('Cada motivo de revisión debe ser texto.');
    }
    return MotivoRevision.fromCode(motivo);
  }).toList(growable: false);
}

class IdcRecord {
  const IdcRecord({
    required this.id,
    required this.jornadaId,
    required this.nombre,
    required this.paterno,
    required this.materno,
    required this.fechaNacimiento,
    required this.municipioInegi,
    required this.filenameStem,
    required this.filename,
    required this.dedupeKey,
    required this.createdAt,
    this.status = SyncStatus.pending,
    this.vinculo = Vinculo.simpatizante,
    this.origenCaptura = OrigenCaptura.credencial,
    this.estado = EstadoRegistro.pendiente,
    this.motivosRevision = const [],
    this.curp,
    this.claveElector,
    this.sourceImageFilename,
    this.numeroTelefonico,
    this.calle,
    this.numeroDomicilio,
    this.colonia,
    this.cp,
    this.seccion,
    this.municipio,
    this.referente,
    this.estadoNacimiento,
    this.imagenReverso,
    this.zonaTelefono,
  });

  final String id;
  final String jornadaId;
  final String nombre;
  final String paterno;
  final String materno;
  final DateTime fechaNacimiento;
  final String municipioInegi;
  final String filenameStem;
  final String filename;
  final String dedupeKey;
  final DateTime createdAt;
  final SyncStatus status;
  final Vinculo vinculo;
  final String? estadoNacimiento;
  final String? imagenReverso;
  final OrigenCaptura origenCaptura;
  final String? zonaTelefono;
  final EstadoRegistro estado;
  final List<MotivoRevision> motivosRevision;
  final String? curp;
  final String? claveElector;
  final String? sourceImageFilename;
  final String? numeroTelefonico;
  final String? calle;
  final String? numeroDomicilio;
  final String? colonia;
  final String? cp;
  final String? seccion;
  final String? municipio;
  final String? referente;

  IdcRecord withDuplicatePossibleReview() {
    final updated = Map<String, Object?>.from(toJson())
      ..['estado'] = EstadoRegistro.revisar.code
      ..['motivos_revision'] = {
        ...motivosRevision.map((motivo) => motivo.code),
        MotivoRevision.duplicadoPosible.code,
      }.toList();
    return IdcRecord.fromJson(updated);
  }

  void validate() {
    if (estado == EstadoRegistro.listo && motivosRevision.isNotEmpty) {
      throw ArgumentError(
          'Un registro LISTO no puede tener motivos de revisión.');
    }
    if (estado == EstadoRegistro.revisar && motivosRevision.isEmpty) {
      throw ArgumentError(
          'Un registro REVISAR requiere un motivo de revisión.');
    }
  }

  factory IdcRecord.fromJson(Map<String, dynamic> json) {
    final record = IdcRecord(
      id: json['identification_code'] as String? ?? json['id'] as String,
      jornadaId: json['jornada_id'] as String,
      nombre: json['nombre'] as String? ?? '',
      paterno: json['paterno'] as String? ?? '',
      materno: json['materno'] as String? ?? '',
      fechaNacimiento: DateTime.parse(json['fecha_nacimiento'] as String),
      municipioInegi: json['municipio_inegi'] as String,
      filenameStem: json['filename_stem'] as String,
      filename: json['filename'] as String,
      dedupeKey: json['dedupe_key'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      status: SyncStatus.values.firstWhere(
        (value) => value.name == json['status'],
        orElse: () => SyncStatus.pending,
      ),
      vinculo: _enumFromName(
        Vinculo.values,
        json['vinculo'] as String?,
        Vinculo.simpatizante,
      ),
      estadoNacimiento: json['estado_nacimiento'] as String?,
      imagenReverso: json['imagen_reverso'] as String?,
      origenCaptura: _enumFromName(
        OrigenCaptura.values,
        json['origen_captura'] as String?,
        OrigenCaptura.credencial,
      ),
      zonaTelefono: json['zona_telefono'] as String?,
      estado: json['estado'] == null
          ? EstadoRegistro.pendiente
          : EstadoRegistro.fromCode(json['estado'] as String),
      motivosRevision: _motivosFromJson(json['motivos_revision']),
      curp: json['curp'] as String?,
      claveElector: json['clave_elector'] as String?,
      sourceImageFilename: json['source_image_filename'] as String?,
      numeroTelefonico: json['numero_telefonico'] as String?,
      calle: json['calle'] as String?,
      numeroDomicilio: json['numero_domicilio'] as String?,
      colonia: json['colonia'] as String?,
      cp: json['cp'] as String?,
      seccion: json['seccion'] as String?,
      municipio: json['municipio'] as String?,
      referente: json['referente'] as String?,
    );
    record.validate();
    return record;
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'identification_code': id,
        'jornada_id': jornadaId,
        'nombre': nombre,
        'paterno': paterno,
        'materno': materno,
        'fecha_nacimiento': fechaNacimiento.toIso8601String(),
        'municipio_inegi': municipioInegi,
        'filename_stem': filenameStem,
        'filename': filename,
        'dedupe_key': dedupeKey,
        'created_at': createdAt.toIso8601String(),
        'status': status.name,
        'vinculo': vinculo.name,
        'estado_nacimiento': estadoNacimiento,
        'imagen_reverso': imagenReverso,
        'origen_captura': origenCaptura.name,
        'zona_telefono': zonaTelefono,
        'estado': estado.code,
        'motivos_revision':
            motivosRevision.map((motivo) => motivo.code).toList(),
        'curp': curp,
        'clave_elector': claveElector,
        'source_image_filename': sourceImageFilename,
        'numero_telefonico': numeroTelefonico,
        'calle': calle,
        'numero_domicilio': numeroDomicilio,
        'colonia': colonia,
        'cp': cp,
        'seccion': seccion,
        'municipio': municipio,
        'referente': referente,
      };
}
