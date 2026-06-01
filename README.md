# Desktop-ID Flutter (`signtoken_desktop`)

Cliente macOS do backend **RemoteID Certisign**. Substitui o legado
C++/Qt (`desktop-id-legado`) por um stack Flutter + Swift nativo +
CryptoTokenKit Extension, preservando o mesmo contrato de assinatura
RSA-PKCS1v15-SHA256 sobre `conteudoAssinavel` exigido pelo backend.

## Stack

- **Flutter / Dart** em [`lib/`](lib/) — UI, services HTTP, parsers de
  config.
- **Swift host app** em [`macos/Runner/`](macos/Runner/) — keychain,
  handlers de `MethodChannel`, registro da extension via `pluginkit`.
- **CryptoTokenKit Extension (`.appex`)** em
  [`macos/CertTokenExtension/`](macos/CertTokenExtension/) — driver de
  smart card virtual que expõe o certificado escolhido para o Keychain
  Access do macOS, intermediando assinaturas via `/api/signature/tokensessao`
  e `/api/signature/requestHashSessionSignature`.

## Arquitetura

```mermaid
flowchart TB
  subgraph FlutterLib [lib/ Flutter Dart]
    UI[main.dart MyHomePage]
    AuthService[services/auth_service.dart]
    CertService[services/certificate_service.dart]
    HttpClient[services/http_client.dart]
    Bridge[native_bridge.dart]
    RemoteCfg[config/remote_config.dart]
    WalletCfgDart[config/wallet_config.dart]
  end

  subgraph HostApp [macos/Runner Swift host]
    Channel[MainFlutterWindow MethodChannel]
    KeyGen[BearerKeyGenerator]
    KeySigner[BearerKeySigner]
    TokenReg[TokenRegistration]
  end

  subgraph AppEx [macos/CertTokenExtension appex]
    Token[Token TokenSession TokenDriver]
    ExtSig[RemoteIdSignature]
    ExtCfg[RemoteConfig WalletConfig]
  end

  Backend[remoteidcertisign.com.br]
  Keychain[Shared keychain group]

  UI --> AuthService --> HttpClient
  UI --> CertService
  CertService --> HttpClient
  CertService --> Bridge
  CertService --> WalletCfgDart
  HttpClient --> RemoteCfg
  HttpClient --> Backend
  Bridge --> Channel
  Channel --> KeyGen
  Channel --> KeySigner
  Channel --> TokenReg
  KeyGen -.write.-> Keychain
  KeySigner -.read+sign.-> Keychain
  TokenReg --> Token
  Token --> ExtSig
  ExtSig -.read+sign.-> Keychain
  ExtSig --> Backend
  Token --> ExtCfg
```

## Fluxo de onboarding

Três fases. As duas primeiras estão prontas e a terceira evoluiu: o
`/carteira` agora roda automático logo após o `usrsenha` e o
`<Wallet>` gravado já carrega `<KeyReference>` por certificado
retornado. Falta o `/create` (e com ele o `<DesktopCode>` real + o
override em `WalletConfig.swift`).

```mermaid
flowchart LR
  P1["Fase 1 PRONTA:
  POST /api/manager/usuarios/login/usrsenha
  email + senha"]
  P2["Fase 2 PRONTA:
  POST /api/manager/desktopid/DesktopCode/carteira
  bearer assinado pela RSA"]
  P3["Fase 3 EM ANDAMENTO:
  WalletWriter grava UserID/UserName/Org + KeyReferences
  TODO POST /api/manager/.../create"]
  P1 --> P2 --> P3
```

### Fase 1 — Login com email/senha

- UI: campos `Email` + `Senha` + botão `Configurar conta` em
  [`lib/main.dart`](lib/main.dart).
- Camada de serviço: [`AuthService.loginUsrSenha`](lib/services/auth_service.dart)
  monta `{"email": ..., "senha": ...}` e chama o endpoint via
  [`RemoteIdHttpClient`](lib/services/http_client.dart).
- DTO: [`LoginResult`](lib/models/login_result.dart) preserva o JSON
  cru em `raw` e expõe os campos `userId`/`userName`/`organizationId`/
  `organizationName` parseados de `id`/`nome`/`organizacaoId`/
  `nomeOrganizacao` para alimentar a Fase 3.
- Sessão: [`AuthSession`](lib/state/auth_session.dart) — singleton em
  memória que guarda o `token` e atalhos para os 4 campos acima.

### Fase 2 — Listar carteira

- UI: botão `Listar certificados (carteira)` renderiza um `ListView`
  de `Card` com nome do titular + emissor (CN extraído do `keyName`).
  O botão segue disponível para inspeção manual da resposta crua, mas
  a chamada também roda automática como parte do `Configurar conta`
  (ver Fase 3).
- Camada de serviço: [`CertificateService.listarCarteira`](lib/services/certificate_service.dart)
  monta `{"momento": "<unix-ts>"}`, pede assinatura ao Swift e POSTa
  com `Authorization: Bearer <sig>`.
- Bearer: [`BearerKeySigner.signBody`](macos/Runner/BearerKeySigner.swift)
  carrega a chave RSA com `applicationTag = "br.com.certisign.signtoken.bearerKey"`
  do keychain compartilhado e assina o `conteudoAssinavel`
  (concatenação alfabética dos campos do body) com PKCS1v15-SHA256.
- DTO: [`CarteiraCertificate`](lib/models/carteira_certificate.dart)
  com getters `displayName` e `issuerCN`. O `displayName` segue a
  ordem `friendlyName → subjectCommonName → "Certificado sem nome"`,
  e o `subjectCommonName` é parseado do DER via
  [`extractSubjectCommonName`](lib/utils/x509_subject.dart) (parser
  ASN.1 minimalista, sem dependência nova) — cobre o caso onde o
  backend não envia `friendlyName`. Parser do envelope tolera shapes
  alternativos (`certificados` / `carteira` / `certificates` /
  legado `devices[].certificates`).

### Fase 3 (EM ANDAMENTO) — escrita do `wallet.xml` + `create`

O que já está no ar:

- [`_configureAccount`](lib/main.dart) encadeia
  `ensureBearerKey` → `loginUsrSenha` → `listarCarteira` →
  `installCertificate(certs[0].base64)` → escrita do `wallet.xml`.
  Falhas do `/carteira` e do install no CTK são soft: o bloco do
  `wallet.xml` ainda é gravado (com `<KeyReferences/>` self-closing
  quando `/carteira` falha) e o motivo aparece no status da UI.
  O install no CTK reusa o mesmo handler do antigo botão "Instalar
  Certificado" (já removido), mas agora recebe o base64 dinamicamente
  do primeiro item da carteira em vez de um valor hardcoded no Swift.
- [`WalletWriter`](lib/services/wallet_writer.dart) — anexa uma nova
  `<RemoteIDInstallation>` no `wallet.xml` do **App Group container**
  compartilhado com a CertTokenExtension
  (`~/Library/Group Containers/SY9CHW6UF7.br.com.certisign.signtoken.shared/wallet.xml`).
  O caminho vem do host Swift via `NativeBridge.walletXmlPath()`
  (handler `walletXmlPath` em
  [`MainFlutterWindow.swift`](macos/Runner/MainFlutterWindow.swift)
  resolve com `FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)`),
  com fallback pra `~/Library/Application Support/br.com.certisign.signtoken/wallet.xml`
  quando o entitlement não está presente. Na primeira chamada, faz seed
  copiando o asset [`assets/config/wallet.xml`](assets/config/wallet.xml)
  bundled. Mantém o formato das linhas 11-30 do asset (indentação 8/12,
  `LastModified` em HTTP-date, escape XML em nomes). Hoje grava
  `UserID`/`UserName`/`OrganizationID`/`OrganizationName` vindos do
  `usrsenha` e popula `<Wallet><KeyReferences>` com um
  `<KeyReference>` por item da carteira (campos `KeyName`,
  `FriendlyName`, `Certificate` e `KeyID` — este último é 20 bytes de
  `Random.secure()` em 40 hex chars, espelhando o formato histórico
  do `<KeyID>` do legado, que também era um identificador local
  aleatório, ver `KeyReference::generateRandomKeyIdIfEmpty` no
  `desktop-id-legado`).
- App Group compartilhado entre host e extension (entitlement
  `com.apple.security.application-groups` em
  [`macos/Runner/DebugProfile.entitlements`](macos/Runner/DebugProfile.entitlements),
  [`macos/Runner/Release.entitlements`](macos/Runner/Release.entitlements)
  e [`macos/CertTokenExtension/CertTokenExtension.entitlements`](macos/CertTokenExtension/CertTokenExtension.entitlements)).
  ID: `SY9CHW6UF7.br.com.certisign.signtoken.shared` — espelha a
  convenção do `keychain-access-groups`.
- Override path-aware ativo nos dois lados:
  [`lib/config/wallet_config.dart`](lib/config/wallet_config.dart)
  faz `_loadFromOverride()` lendo do mesmo caminho do `WalletWriter` e
  faz merge `{...bundle, ...override}` (override vence). No Swift,
  [`WalletConfig.mergeOverrideIfPresent`](macos/CertTokenExtension/WalletConfig.swift)
  faz `defaults.merging(override) { _, new in new }` e invalida o cache
  por `mtime` do override: cada acesso a um getter chama
  `ensureFresh()`, que faz `stat()` no `wallet.xml` do Group Container
  e re-merge quando o arquivo é criado, modificado ou removido. Custo
  por leitura: 1 stat() + lock; reparse só quando mtime difere. Isso
  permite que a extension reflita o XML novo após `Configurar conta`
  sem relançar o appex. Quando o override não existe ainda (primeira
  execução pré-`Configurar conta`), o bundle vale.
- Sem dedup por enquanto: cada clique em **Configurar conta** anexa um
  bloco novo (e regenera os `KeyID`s). A política de dedup/atualização
  entra junto com o `/create`.

O que ainda falta:

- [`BearerKeyGenerator.generate`](macos/Runner/BearerKeyGenerator.swift)
  já cria o par RSA-2048 no keychain e devolve a publicKey em PEM,
  exposto via [`NativeBridge.generateBearerKey`](lib/native_bridge.dart).
  Reaproveitar essa publicKey no body do `/create`.
- Após `/create` retornar (`installationCode` + dados do desktop),
  preencher `<DesktopCode>` real (hoje usa o valor do asset bundled)
  e aplicar dedup por `UserID` antes de anexar o bloco novo.

## Configuração

Dois arquivos de config, ambos empacotados como assets do Flutter:

- [`assets/config/remoteid.properties`](assets/config/remoteid.properties)
  define `remoteid.url` (host do backend). Lido por
  [`RemoteConfig`](lib/config/remote_config.dart) (Dart) e
  [`RemoteConfig`](macos/CertTokenExtension/RemoteConfig.swift) (Swift,
  appex).
- [`assets/config/wallet.xml`](assets/config/wallet.xml) define
  identidade do desktop (`<DesktopCode>`, `<UserID>`) e os
  `<KeyReference>` instalados. Lido por
  [`WalletConfig`](lib/config/wallet_config.dart) (Dart) e
  [`WalletConfig`](macos/CertTokenExtension/WalletConfig.swift) (Swift,
  appex). O asset bundled é apenas o **seed**; em runtime tanto o
  [`WalletWriter`](lib/services/wallet_writer.dart) quanto os dois
  `WalletConfig`s preferem a cópia gravável no App Group container
  (`~/Library/Group Containers/SY9CHW6UF7.br.com.certisign.signtoken.shared/wallet.xml`),
  caindo no bundle só quando o override ainda não existe. É essa cópia
  no Group Container que casa Dart + extension sem rebuild.

## Bridge Flutter ↔ Swift

`MethodChannel`: `com.example.sample_flutter/bearer_key`
([`MainFlutterWindow.swift`](macos/Runner/MainFlutterWindow.swift)).

| Método Dart                                                                       | Handler Swift                       | Função                                       |
| --------------------------------------------------------------------------------- | ----------------------------------- | -------------------------------------------- |
| [`NativeBridge.generateBearerKey`](lib/native_bridge.dart)                        | `BearerKeyGenerator.generate`       | Cria RSA-2048 no keychain, devolve PEM       |
| [`NativeBridge.installCertificate(base64)`](lib/native_bridge.dart)               | `TokenRegistration.registerIfPossible(base64:)` | Registra cert recebido do `/carteira` no CryptoTokenKit |
| [`NativeBridge.signRemoteIdBearer`](lib/native_bridge.dart)                       | `BearerKeySigner.signBody`          | Assina body p/ `Authorization: Bearer`       |
| [`NativeBridge.walletXmlPath`](lib/native_bridge.dart)                            | `SharedContainer.walletURL`         | Resolve `wallet.xml` no App Group container  |

## Mapa rápido de arquivos

```text
lib/
  main.dart                      UI única (Configurar conta: login +
                                 carteira + install CTK; Listar carteira)
  native_bridge.dart             Wrapper do MethodChannel
  config/
    remote_config.dart           Lê remoteid.properties
    wallet_config.dart           Lê wallet.xml (regex DesktopCode)
  models/
    login_result.dart            DTO do /login/usrsenha
    carteira_certificate.dart    DTO de cada item da carteira
  services/
    http_client.dart             POST JSON com bearer + log de req/resp
    auth_service.dart            /usuarios/login/usrsenha
    certificate_service.dart     /desktopid/<id>/carteira
    wallet_writer.dart           Seed do asset + append de
                                 <RemoteIDInstallation> no wallet.xml
                                 gravável (Application Support)
  state/
    auth_session.dart            Token + atalhos de userId/userName/
                                 organizationId/organizationName em memória
  utils/
    x509_subject.dart            Parser DER minimalista p/ extrair
                                 Subject CN (fallback de displayName)

macos/Runner/                    Host app (entitlements + keychain)
  AppDelegate.swift
  MainFlutterWindow.swift        MethodChannel handlers
  BearerKeyGenerator.swift       Cria RSA no keychain compartilhado
  BearerKeySigner.swift          Assina body com a RSA do keychain
  TokenRegistration.swift        Registra cert (base64 por parâmetro)
                                 no CryptoTokenKit
  SharedContainer.swift          Resolve wallet.xml no App Group
  DebugProfile.entitlements      app-sandbox + network.client +
  Release.entitlements           keychain-access-groups + smartcard +
                                 application-groups

macos/CertTokenExtension/        appex (smart card virtual)
  Token.swift / TokenDriver.swift / TokenSession.swift
  RemoteIdSignature.swift        Assina + chama /tokensessao e
                                 /requestHashSessionSignature
  RemoteConfig.swift             Lê remoteid.properties no appex
  WalletConfig.swift             Lê wallet.xml no appex
  FileLogger.swift               Logs persistentes p/ debug do appex
```

## Dev workflow

```bash
flutter pub get                       # depois de mexer em pubspec.yaml
flutter analyze                       # zero issues exigido
flutter test                          # smoke + unit
flutter run -d macos                  # desenvolvimento
flutter build macos --debug           # checa que Swift compila limpo
```

Verificar a extension no host registrado:

```bash
pluginkit -m -i br.com.certisign.signtoken.CertTokenExtension
```

Logs do appex (executa fora do processo da app, não aparece no
terminal do `flutter run`). O appex roda sandboxed, então o
`FileLogger` grava dentro do container dele:

```bash
tail -f "$HOME/Library/Containers/br.com.certisign.signtoken.CertTokenExtension/Data/Library/Logs/CertTokenExtension.log"
# ou Console.app filtrando por subsystem br.com.certisign.signtoken.CertTokenExtension
```

## Convenções importantes

- **`conteudoAssinavel`** — concatenação alfabética dos campos do body,
  espelhada em [`BearerKeySigner.swift`](macos/Runner/BearerKeySigner.swift)
  (host) e [`RemoteIdSignature.swift`](macos/CertTokenExtension/RemoteIdSignature.swift)
  (appex). Manter as duas em sincronia ao adicionar campos novos.
- **Keychain access group**:
  `SY9CHW6UF7.br.com.certisign.signtoken.shared`. Tanto Runner quanto
  appex declaram em entitlements e leem/escrevem com
  `kSecUseDataProtectionKeychain = true`.
- **DTOs preservam `raw`** — `LoginResult.raw` e `CarteiraCertificate.raw`
  guardam o JSON cru. Quando o backend mudar/expandir campos, ler de
  `raw` antes de criar campos tipados novos evita perda de dados.
- **Logs**: o `RemoteIdHttpClient` faz `debugPrint` de request/response
  com prefixo `RemoteIdHttpClient:`. Para o appex use o `FileLogger`
  (gravação assíncrona em arquivo + `os_log`).
