import 'dart:convert';
import 'dart:typed_data';

/// Extrai o `Common Name` do `subject` de um certificado X.509 codificado em
/// DER + base64. Devolve `null` quando a entrada e vazia, nao decodifica
/// como DER, ou quando o ASN.1 nao bate com o shape esperado de um
/// `Certificate` (RFC 5280). E tolerante de proposito: o backend manda o
/// `friendlyName` pronto na maioria dos casos e essa funcao so aparece
/// como fallback de UI — qualquer falha cai num "Certificado sem nome"
/// la em [`CarteiraCertificate.displayName`].
String? extractSubjectCommonName(String? certBase64) {
  if (certBase64 == null) return null;
  final cleaned = certBase64.replaceAll(RegExp(r'\s+'), '');
  if (cleaned.isEmpty) return null;
  Uint8List der;
  try {
    der = base64.decode(cleaned);
  } on FormatException {
    return null;
  }
  try {
    return _SubjectCnParser(der).parse();
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

/// Parser minimalista de DER: caminha apenas ate o campo `subject` do
/// `TBSCertificate` e extrai o atributo CN (`OID 2.5.4.3`).
///
/// Estrutura percorrida (RFC 5280 §4.1):
/// ```
/// Certificate ::= SEQUENCE {
///   tbsCertificate       SEQUENCE {
///     [0] version (opcional)
///     serialNumber       INTEGER,
///     signature          AlgorithmIdentifier,
///     issuer             Name,
///     validity           SEQUENCE,
///     subject            Name,    <- alvo
///     ...
///   }
///   ...
/// }
///
/// Name ::= SEQUENCE OF SET OF AttributeTypeAndValue
/// AttributeTypeAndValue ::= SEQUENCE { type OID, value ANY }
/// ```
class _SubjectCnParser {
  _SubjectCnParser(this.bytes);

  final Uint8List bytes;

  String? parse() {
    final cert = _readTlv(bytes, 0);
    if (cert.tag != _tagSequence) return null;

    final tbs = _readTlv(cert.contents, 0);
    if (tbs.tag != _tagSequence) return null;

    final tbsContents = tbs.contents;
    int offset = 0;

    if (tbsContents.isNotEmpty && tbsContents[0] == _tagContext0) {
      offset = _readTlv(tbsContents, offset).endOffset;
    }
    offset = _readTlv(tbsContents, offset).endOffset; // serialNumber
    offset = _readTlv(tbsContents, offset).endOffset; // signature alg
    offset = _readTlv(tbsContents, offset).endOffset; // issuer
    offset = _readTlv(tbsContents, offset).endOffset; // validity

    final subject = _readTlv(tbsContents, offset);
    if (subject.tag != _tagSequence) return null;
    return _findCommonName(subject.contents);
  }

  static String? _findCommonName(Uint8List rdnSequence) {
    int offset = 0;
    while (offset < rdnSequence.length) {
      final rdn = _readTlv(rdnSequence, offset);
      offset = rdn.endOffset;
      if (rdn.tag != _tagSet) continue;

      int rdnOffset = 0;
      while (rdnOffset < rdn.contents.length) {
        final atv = _readTlv(rdn.contents, rdnOffset);
        rdnOffset = atv.endOffset;
        if (atv.tag != _tagSequence) continue;

        final type = _readTlv(atv.contents, 0);
        if (type.tag != _tagOid) continue;
        if (!_isCommonNameOid(type.contents)) continue;

        final value = _readTlv(atv.contents, type.endOffset);
        return _decodeAsn1String(value.tag, value.contents);
      }
    }
    return null;
  }

  /// OID 2.5.4.3 (CN) -> bytes DER `55 04 03`.
  static bool _isCommonNameOid(Uint8List oid) =>
      oid.length == 3 && oid[0] == 0x55 && oid[1] == 0x04 && oid[2] == 0x03;

  static String? _decodeAsn1String(int tag, Uint8List value) {
    switch (tag) {
      case 0x0C: // UTF8String — caso comum no ICP-Brasil
      case 0x13: // PrintableString (subset ASCII)
      case 0x16: // IA5String (ASCII)
      case 0x1A: // VisibleString
        try {
          return utf8.decode(value);
        } on FormatException {
          return latin1.decode(value);
        }
      case 0x14: // TeletexString — frequentemente Latin-1 no mundo real
        return latin1.decode(value);
      case 0x1E: // BMPString — UTF-16BE
        if (value.length.isOdd) return null;
        final units = List<int>.generate(
          value.length ~/ 2,
          (i) => (value[i * 2] << 8) | value[i * 2 + 1],
        );
        return String.fromCharCodes(units);
      default:
        return null;
    }
  }
}

class _Tlv {
  const _Tlv(this.tag, this.contents, this.endOffset);

  final int tag;
  final Uint8List contents;
  final int endOffset;
}

const int _tagSequence = 0x30;
const int _tagSet = 0x31;
const int _tagOid = 0x06;
const int _tagContext0 = 0xA0;

_Tlv _readTlv(Uint8List bytes, int offset) {
  if (offset >= bytes.length) {
    throw const FormatException('ASN.1: offset alem do fim do buffer');
  }
  final tag = bytes[offset];
  int idx = offset + 1;
  if (idx >= bytes.length) {
    throw const FormatException('ASN.1: faltou byte de length');
  }
  int length = bytes[idx++];
  if ((length & 0x80) != 0) {
    final n = length & 0x7F;
    if (n == 0 || n > 4 || idx + n > bytes.length) {
      throw FormatException('ASN.1: length nao suportado ($length)');
    }
    length = 0;
    for (int i = 0; i < n; i++) {
      length = (length << 8) | bytes[idx++];
    }
  }
  final end = idx + length;
  if (end > bytes.length) {
    throw const FormatException('ASN.1: length excede o buffer');
  }
  return _Tlv(tag, Uint8List.sublistView(bytes, idx, end), end);
}
