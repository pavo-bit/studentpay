import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/core/payment/edge_provider_adapter.dart';
import 'package:student_pay/core/payment/payment_environment.dart';
import 'package:student_pay/core/payment/payment_provider.dart';
import 'package:student_pay/core/payment/webhook_crypto.dart';
import 'package:student_pay/core/payment/webhook_pipeline.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/shared/repositories.dart';

/// Fake edge transport: scripted responses keyed by path; records calls.
class FakeTransport implements ProviderTransport {
  final Map<String, Map<String, dynamic>> routes;
  final List<String> calls = [];
  bool throwOnCall = false;

  FakeTransport(this.routes);

  @override
  Future<Map<String, dynamic>> post(
    Uri url,
    Map<String, String> headers,
    Map<String, dynamic> body,
  ) async {
    calls.add('POST ${url.path}');
    if (throwOnCall) throw Exception('socket closed');
    final res = routes[url.path];
    if (res == null) throw Exception('404 ${url.path}');
    return res;
  }

  @override
  Future<Map<String, dynamic>> get(
    Uri url,
    Map<String, String> headers,
  ) async {
    calls.add('GET ${url.path}');
    if (throwOnCall) throw Exception('socket closed');
    final res = routes[url.path];
    if (res == null) throw Exception('404 ${url.path}');
    return res;
  }
}

EdgeProviderAdapter adapter(FakeTransport t) => EdgeProviderAdapter(
      transport: t,
      intentsUrl: Uri.parse('https://edge.local/payments-create-intent'),
      statusUrl: Uri.parse('https://edge.local/payments-status'),
      keyId: 'test_key',
    );

Map<String, dynamic> envelope({
  String eventId = 'EVT-1',
  String type = 'charge.succeeded',
  String reference = 'REF-1',
  String status = 'succeeded',
  double amount = 500,
  String at = '2026-10-07T10:00:00Z',
}) =>
    {
      'event_id': eventId,
      'type': type,
      'resource': {
        'reference': reference,
        'status': status,
        'amount': amount,
        'currency': 'INR',
        'at': at,
      },
    };

void main() {
  group('AppEnvironment', () {
    test('test lanes default to development with simulation allowed', () {
      expect(AppEnvironment.current, AppEnvironment.development);
      expect(AppEnvironment.isProduction, isFalse);
      expect(AppEnvironment.simulationAllowed, isTrue);
      // Must not throw outside production.
      AppEnvironment.requireRealProviders(
          usingSimulation: true, what: 'payment gateway');
    });

    test('simulated gateway constructs fine in non-production', () {
      final svc = PaymentService.demo(FinanceEngine.fromMocks());
      expect(svc.gateway, isA<SimulatedPaymentGateway>());
    });
  });

  group('Sha256 (FIPS 180-4 / RFC 4237 vectors)', () {
    test('empty string', () {
      expect(Sha256.hexDigest(''),
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    });

    test('abc', () {
      expect(Sha256.hexDigest('abc'),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    });

    test('HMAC case 1: 0x0b*20 / "Hi There"', () {
      final mac = Sha256.hmacHex(List.filled(20, 0x0b), 'Hi There');
      expect(mac,
          'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7');
    });

    test('HMAC case 2: Jefe', () {
      final mac = Sha256.hmacHex('Jefe'.codeUnits, 'what do ya want for nothing?');
      expect(mac,
          '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
    });
  });

  group('Webhook envelope parsing', () {
    test('canonical body parses with status mapping', () {
      final e = parseWebhookEnvelope(provider: 'testpay', body: envelope());
      expect(e.eventId, 'EVT-1');
      expect(e.providerReference, 'REF-1');
      expect(e.status, ProviderPaymentStatus.succeeded);
      expect(e.amount, 500);
    });

    test('provider status synonyms map; unknown stays unknown', () {
      for (final s in ['captured', 'paid', 'approved']) {
        expect(
            parseWebhookEnvelope(
                    provider: 't', body: envelope(status: s))
                .status,
            ProviderPaymentStatus.succeeded);
      }
      expect(
          parseWebhookEnvelope(
                  provider: 't', body: envelope(status: 'weird_new'))
              .status,
          ProviderPaymentStatus.unknown);
    });

    test('epoch-seconds timestamps parse; missing fields throw typed', () {
      final e = parseWebhookEnvelope(
          provider: 't',
          body: {
            'event_id': 'E',
            'type': 'x',
            'resource': {
              'reference': 'R',
              'status': 'pending',
              'at': 1728216000,
            },
          });
      expect(e.providerTimestamp.isUtc, isTrue);
      expect(
          () => parseWebhookEnvelope(provider: 't', body: {'nope': 1}),
          throwsA(isA<ProviderFailure>().having(
              (f) => f.retryable, 'retryable', isFalse)));
    });
  });

  group('WebhookPipeline', () {
    const secret = [1, 2, 3, 4, 5];
    const now = '2026-10-07T10:00:00Z';
    final at = DateTime.parse(now);

    String sign(String raw) => Sha256.hmacHex(secret, raw);
    const raw = '{"event_id":"EVT-1"}';

    test('good delivery applies; bad signature fails closed', () {
      const pipeline = WebhookPipeline();
      final store = WebhookReplayStore();
      final ok = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: sign(raw),
        body: envelope(),
        store: store,
        now: at,
      );
      expect(ok.kind, WebhookDecisionKind.apply);
      store.markSeen('testpay', 'EVT-1');

      final bad = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: '0' * 64,
        body: envelope(),
        store: WebhookReplayStore(),
        now: at,
      );
      expect(bad.kind, WebhookDecisionKind.failed);
      expect(bad.failure?.kind, ProviderFailureKind.webhookUnverified);
      expect(bad.failure?.retryable, isFalse);
    });

    test('replay and out-of-order are duplicates, never re-applied', () {
      const pipeline = WebhookPipeline();
      final store = WebhookReplayStore();
      store.markSeen('testpay', 'EVT-1');
      final replay = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: sign(raw),
        body: envelope(),
        store: store,
        now: at,
      );
      expect(replay.kind, WebhookDecisionKind.duplicate);

      store.advanceWatermark('REF-1', at);
      final older = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: sign(raw),
        body: envelope(
            eventId: 'EVT-0', at: '2026-10-07T09:55:00Z'),
        store: store,
        now: at,
      );
      expect(older.kind, WebhookDecisionKind.duplicate);
    });

    test('stale and unknown-status deliveries are ignored, not applied',
        () {
      const pipeline = WebhookPipeline();
      final stale = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: sign(raw),
        body: envelope(at: '2026-10-06T10:00:00Z'),
        store: WebhookReplayStore(),
        now: at,
      );
      expect(stale.kind, WebhookDecisionKind.ignored);

      final unknown = pipeline.intake(
        provider: 'testpay',
        secret: secret,
        rawBody: raw,
        signature: sign(raw),
        body: envelope(status: 'weird_new'),
        store: WebhookReplayStore(),
        now: at,
      );
      expect(unknown.kind, WebhookDecisionKind.ignored);
    });
  });

  group('EdgeProviderAdapter with fake transport', () {
    test('create + status round-trip without secrets on client', () async {
      final t = FakeTransport({
        '/payments-create-intent': {
          'provider_reference': 'PROV-1',
          'status': 'pending',
          'amount': 500,
          'currency': 'INR',
          'deep_link': 'upi://pay?ref=PROV-1',
        },
        '/payments-status': {
          'provider_reference': 'PROV-1',
          'status': 'succeeded',
          'amount': 500,
          'currency': 'INR',
        },
      });
      final a = adapter(t);
      final created = await a.createCollectIntent(
        amount: 500,
        currency: 'INR',
        idempotencyKey: 'K-1',
        metadata: const {},
      );
      expect(created.providerReference, 'PROV-1');
      expect(created.status, ProviderPaymentStatus.pending);
      expect(created.deepLink, isNotNull);
      final st = await a.fetchStatus('PROV-1');
      expect(st.status, ProviderPaymentStatus.succeeded);
      expect(t.calls.length, 2);
    });

    test('edge decline maps typed non-retryable; transport down is unavailable',
        () async {
      final declined = FakeTransport({
        '/payments-create-intent': {
          'error': 'insufficient funds',
          'code': 'declined',
        },
      });
      expect(
          () => adapter(declined).createCollectIntent(
              amount: 1,
              currency: 'INR',
              idempotencyKey: 'K',
              metadata: const {}),
          throwsA(isA<ProviderFailure>()
              .having((f) => f.kind, 'kind',
                  ProviderFailureKind.providerDeclined)
              .having((f) => f.retryable, 'retryable', isFalse)));

      final down = FakeTransport({})..throwOnCall = true;
      expect(
          () => adapter(down).fetchStatus('X'),
          throwsA(isA<ProviderFailure>().having((f) => f.kind, 'kind',
              ProviderFailureKind.serviceUnavailable)));
    });

    test('missing reference is a non-retryable contract breach', () async {
      final t = FakeTransport({
        '/payments-status': {'status': 'succeeded'}
      });
      expect(
          () => adapter(t).fetchStatus('X'),
          throwsA(isA<ProviderFailure>().having(
              (f) => f.retryable, 'retryable', isFalse)));
    });
  });

  group('Cross-instance idempotency (restart/app-instance safety)', () {
    test('two service instances, one backend: same key ledgers once',
        () async {
      final ledger = <String, double>{};
      PaymentRepository backend() => _FakeIdempotentBackend(ledger);
      PaymentIntent intent() => PaymentIntent.create(
          amount: 250, recipient: 'Rahul', idempotencyKey: 'RESTART-1');

      // Instance 1 (e.g. before app termination).
      final s1 = PaymentService(
        engine: FinanceEngine.fromMocks(),
        gateway: SimulatedPaymentGateway(),
        backend: backend(),
      );
      final r1 = await s1.executeAuthoritative(intent());
      expect(r1.succeeded, isTrue);

      // Instance 2 (fresh process): same key replays, never re-ledgers.
      final s2 = PaymentService(
        engine: FinanceEngine.fromMocks(),
        gateway: SimulatedPaymentGateway(),
        backend: backend(),
      );
      final r2 = await s2.executeAuthoritative(intent());
      expect(r2.succeeded, isTrue);
      expect(r2.reference, r1.reference);
      expect(ledger.length, 1);
    });
  });
}

/// Backend fake mirroring the DB unique constraint: same key replays the
/// original receipt instead of a second ledger event.
class _FakeIdempotentBackend extends PaymentRepository {
  final Map<String, double> ledger;
  _FakeIdempotentBackend(this.ledger);

  @override
  Future<bool> pay({required double amount, required String merchant}) async =>
      true;

  @override
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async {
    final key = idempotencyKey ?? 'auto';
    if (!ledger.containsKey(key)) ledger[key] = amount;
    return PaymentReceipt(
      transactionId: 'txn-$key',
      reference: key,
      amount: ledger[key]!,
      status: 'completed',
    );
  }
}
