import 'package:flutter_test/flutter_test.dart';

import 'package:sample_flutter/models/carteira_certificate.dart';
import 'package:sample_flutter/utils/x509_subject.dart';

/// Certificado ICP-Brasil (`AC Certisign RFB G5`) tirado de
/// [`assets/config/wallet.xml`]. Subject CN esperado:
/// `VICTOR YUJI MAEHIRA:27709797873`.
const _icpBrasilCertBase64 =
    'MIIH0TCCBbmgAwIBAgIQX8ecxezmYmBILGOc4X+wZzANBgkqhkiG9w0BAQsFADB4MQswCQYDVQQG'
    'EwJCUjETMBEGA1UEChMKSUNQLUJyYXNpbDE2MDQGA1UECxMtU2VjcmV0YXJpYSBkYSBSZWNlaXRh'
    'IEZlZGVyYWwgZG8gQnJhc2lsIC0gUkZCMRwwGgYDVQQDExNBQyBDZXJ0aXNpZ24gUkZCIEc1MB4X'
    'DTI2MDQxNjE3MjExOFoXDTI4MTAxNDE3MjExOFowgegxCzAJBgNVBAYTAkJSMRMwEQYDVQQKDApJ'
    'Q1AtQnJhc2lsMRwwGgYDVQQLDBNWaWRlb0NvbmZlcsODwqpuY2lhMRcwFQYDVQQLDA4wMTU1NDI4'
    'NTAwMDE3NTE2MDQGA1UECwwtU2VjcmV0YXJpYSBkYSBSZWNlaXRhIEZlZGVyYWwgZG8gQnJhc2ls'
    'IC0gUkZCMRUwEwYDVQQLDAxSRkIgZS1DUEYgQTMxFDASBgNVBAsMCyhlbSBicmFuY28pMSgwJgYD'
    'VQQDDB9WSUNUT1IgWVVKSSBNQUVISVJBOjI3NzA5Nzk3ODczMIIBIjANBgkqhkiG9w0BAQEFAAOC'
    'AQ8AMIIBCgKCAQEAudOA80k1wJEJucAb0vo7hE5KiJcu7nOjVka+HCFNuJiERJ3AZyIl4ZNfwz8k'
    't6mJI+FdrZhkNfQx87VLLCebbNwSVnkZJcoFwmny6sfcMH62p0l0FKLJ8eL9Hh51PTkAoFcVfXm5'
    'hKvfci1eA3Ebd1u3FsmnsnHzvSPorMutGnUs09XViEssPfiXUpqcU/+xwGFCEF4R5cfVkrdNP641'
    'TjTlkRqqGOSuaa5z7/6bEjJKB8oTcJd+EvNT/27iFKLJdn1VsalAiFyy3xnYPewvCEWvNRhVMRvZ'
    'olAdXrY41nrVT0JcPHs/gBRtqT0Uz5VRmBLqfZ/+WuO/h0iMriJjkQIDAQABo4IC5DCCAuAwgZMG'
    'A1UdEQSBizCBiKA4BgVgTAEDAaAvBC0wNjAyMTk3OTI3NzA5Nzk3ODczMDAwMDAwMDAwMDAwMDAw'
    'MDAwMDAwMDAwMDCgFwYFYEwBAwagDgQMMDAwMDAwMDAwMDAwoB4GBWBMAQMFoBUEEzAwMDAwMDAw'
    'MDAwMDAwMDAwMDCBE3Z5bWFlaGlyYUBnbWFpbC5jb20wCQYDVR0TBAIwADAfBgNVHSMEGDAWgBRT'
    'fX+dvtFh0CC62p/jiacTc1jNQjB/BgNVHSAEeDB2MHQGBmBMAQIDBjBqMGgGCCsGAQUFBwIBFlxo'
    'dHRwOi8vaWNwLWJyYXNpbC5jZXJ0aXNpZ24uY29tLmJyL3JlcG9zaXRvcmlvL2RwYy9BQ19DZXJ0'
    'aXNpZ25fUkZCL0RQQ19BQ19DZXJ0aXNpZ25fUkZCLnBkZjCBvAYDVR0fBIG0MIGxMFegVaBThlFo'
    'dHRwOi8vaWNwLWJyYXNpbC5jZXJ0aXNpZ24uY29tLmJyL3JlcG9zaXRvcmlvL2xjci9BQ0NlcnRp'
    'c2lnblJGQkc1L0xhdGVzdENSTC5jcmwwVqBUoFKGUGh0dHA6Ly9pY3AtYnJhc2lsLm91dHJhbGNy'
    'LmNvbS5ici9yZXBvc2l0b3Jpby9sY3IvQUNDZXJ0aXNpZ25SRkJHNS9MYXRlc3RDUkwuY3JsMA4G'
    'A1UdDwEB/wQEAwIF4DAdBgNVHSUEFjAUBggrBgEFBQcDAgYIKwYBBQUHAwQwgawGCCsGAQUFBwEB'
    'BIGfMIGcMF8GCCsGAQUFBzAChlNodHRwOi8vaWNwLWJyYXNpbC5jZXJ0aXNpZ24uY29tLmJyL3Jl'
    'cG9zaXRvcmlvL2NlcnRpZmljYWRvcy9BQ19DZXJ0aXNpZ25fUkZCX0c1LnA3YzA5BggrBgEFBQcw'
    'AYYtaHR0cDovL29jc3AtYWMtY2VydGlzaWduLXJmYi5jZXJ0aXNpZ24uY29tLmJyMA0GCSqGSIb3'
    'DQEBCwUAA4ICAQAhYHZUBauwOSBSYY0aoZRd+lCItQKGEdZBN8lv/CYUFxaOlLgDN4oF75Kl++fY'
    'Y/28Qu9XymkUqpAIai0vtNX5EYbnzEpL3kJSTilpgF0IB9ZOYr/Krn3h1fJXl0c379LLw1myiml/'
    'w3aIGv3kJey+++/5ziri1yZ9CzCY1+ftIpTgp/vhXRH4NejamtD25Aob1dOSsczQTenSWEryZ6Y2'
    'kKiuwSn1hGRn9DOi7SssKGB0NvBzl3bkzqo9U3jPXDsY4G7WPN+LCcrLxUeImVV/9mbgp55k12h3'
    'WQPo6hkq2cfGnBtEr0I+Sdpnio93D8/PQXEBXz3lYh0wcOSefXFVpMMNVrc6jb+f2hlSIVRC5JRX'
    'tUCXnlK9um04ZFEwhYLgTqJL823fMRLAjT9Skp/PP7/hOHbJ9G+MEUapwS/dDmXIZQXp0gvphy/Z'
    'z7WdrcNI1nX5ucI+9ezViuMjK2abiB1t6m4zsTuJhs+fgfbQnCAimcPrRWEZoQUN+SbEsbJlPub4'
    'ueOr2mpV+vPIAaAUnAajjuw+eA7DTwLHbICLZ9qRvq/q7frrgogomm2aJbpDJXNZXC1O+X8l9SVb'
    'Sll+bhutYxfuRkYcW98y/lgnsDuBuyFUOgBmxT6ak4xHg2v6xdiZ2fh5bxcczilE1+EFCC+kV3Rf'
    'qxrFqTLkaUxioA==';

void main() {
  group('extractSubjectCommonName', () {
    test('extrai CN UTF8String do certificado ICP-Brasil', () {
      expect(
        extractSubjectCommonName(_icpBrasilCertBase64),
        'VICTOR YUJI MAEHIRA:27709797873',
      );
    });

    test('aceita base64 com whitespace (quebras de linha do XML)', () {
      final wrapped = _icpBrasilCertBase64.replaceAllMapped(
        RegExp(r'.{40}'),
        (m) => '${m.group(0)}\n  ',
      );
      expect(
        extractSubjectCommonName(wrapped),
        'VICTOR YUJI MAEHIRA:27709797873',
      );
    });

    test('devolve null pra null/vazio/whitespace puro', () {
      expect(extractSubjectCommonName(null), isNull);
      expect(extractSubjectCommonName(''), isNull);
      expect(extractSubjectCommonName('   \n\t '), isNull);
    });

    test('devolve null pra base64 invalido', () {
      expect(extractSubjectCommonName('!!!nao-eh-base64!!!'), isNull);
    });

    test('devolve null pra DER que nao e um Certificate', () {
      // base64 de "hello" — decodifica OK, mas o primeiro byte nao e 0x30.
      expect(extractSubjectCommonName('aGVsbG8='), isNull);
    });
  });

  group('CarteiraCertificate.displayName', () {
    test('prioriza friendlyName quando o backend manda', () {
      final cert = CarteiraCertificate.fromJson({
        'friendlyName': 'VICTOR YUJI MAEHIRA:27709797873',
        'keyName': 'serial;CN=AC Certisign RFB G5,O=ICP-Brasil,C=BR',
        'base64': _icpBrasilCertBase64,
      });
      expect(cert.displayName, 'VICTOR YUJI MAEHIRA:27709797873');
      expect(cert.subjectCommonName, 'VICTOR YUJI MAEHIRA:27709797873');
    });

    test('cai no subject CN do DER quando friendlyName falta', () {
      final cert = CarteiraCertificate.fromJson({
        'keyName': 'serial;CN=AC Certisign RFB G5,O=ICP-Brasil,C=BR',
        'base64': _icpBrasilCertBase64,
      });
      expect(cert.friendlyName, isNull);
      expect(cert.displayName, 'VICTOR YUJI MAEHIRA:27709797873');
    });

    test('cai no subject CN quando friendlyName vem como string vazia', () {
      final cert = CarteiraCertificate.fromJson({
        'friendlyName': '   ',
        'base64': _icpBrasilCertBase64,
      });
      expect(cert.displayName, 'VICTOR YUJI MAEHIRA:27709797873');
    });

    test('mantem fallback literal quando nao tem friendlyName nem base64', () {
      final cert = CarteiraCertificate.fromJson({
        'keyName': 'serial;CN=AC Certisign RFB G5,O=ICP-Brasil,C=BR',
      });
      expect(cert.displayName, 'Certificado sem nome');
    });
  });
}
