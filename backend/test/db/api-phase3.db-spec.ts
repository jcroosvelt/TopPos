import { ApiHarness, Tenant, uniq } from './api-harness';

const CASHIER = ['sales.view', 'sales.create', 'products.view', 'cash.manage'];
const MANAGER = [
  ...CASHIER,
  'sales.cancel',
  'sales.refund',
  'sales.discount',
  'reports.view',
  'inventory.view',
];

describe('API Phase 3 — caisse et ventes (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let acme: Tenant;
  let globex: Tenant;
  let owner: string;
  let gOwner: string;
  let branchId: string;
  let unitPce: string;
  let cashMethod: string;
  let cardMethod: string;

  const key = () => `k-${uniq()}-abcdef`;

  /** Utilisateur (rôle sur mesure) avec sa caisse ouverte dans la succursale par défaut. */
  async function till(perms: string[], float = '100.00') {
    const u = await h.userWith(owner, acme, perms);
    const s = await h
      .post(u.token, '/cash-sessions', { branchId, openingFloat: float })
      .expect(201);
    return { token: u.token, id: u.id, sessionId: s.body.id as string };
  }

  async function product(
    price: string,
    stock: string | null,
    extra: Record<string, unknown> = {},
    variant: Record<string, unknown> = {},
  ) {
    const res = await h
      .post(owner, '/products', {
        name: `Article ${uniq()}`,
        unitId: unitPce,
        variants: [{ salePrice: price, costPrice: '1', ...variant }],
        ...extra,
      })
      .expect(201);
    const v = res.body.variants[0].id as string;
    if (stock) {
      await h
        .post(owner, '/stock/movements', {
          branchId,
          variantId: v,
          type: 'initial',
          quantity: stock,
        })
        .expect(201);
    }
    return { productId: res.body.id as string, variantId: v };
  }

  const stockOf = async (variantId: string) =>
    (await h.get(owner, `/stock/balances?branchId=${branchId}&variantId=${variantId}`).expect(200))
      .body.items[0]?.quantity;

  const sell = (token: string, lines: object[], payments: object[], k = key()) =>
    h.post(token, '/sales', { lines, payments }).set('Idempotency-Key', k);

  beforeAll(async () => {
    await h.start();
    acme = await h.provision('acme');
    globex = await h.provision('globex');
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    unitPce = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
      id: string;
      code: string;
    }>;
    cashMethod = methods.find((m) => m.code === 'cash')!.id;
    cardMethod = methods.find((m) => m.code === 'card')!.id;
  });

  afterAll(async () => {
    await h.stop();
  });

  describe('moyens de paiement et sessions', () => {
    it('le provisionnement crée les moyens de paiement de base ; le code est unique', async () => {
      const methods = (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        code: string;
      }>;
      expect(methods.map((m) => m.code).sort()).toEqual([
        'card',
        'cash',
        'moncash',
        'natcash',
        'other',
        'transfer',
      ]);
      await h
        .post(owner, '/payment-methods', { code: 'cash', name: 'Doublon', kind: 'cash' })
        .expect(409);
      const created = await h
        .post(owner, '/payment-methods', {
          code: `bon_${uniq().slice(0, 6)}`,
          name: 'Bon',
          kind: 'other',
        })
        .expect(201);
      await h
        .patch(owner, `/payment-methods/${created.body.id}`, { version: 1, isActive: false })
        .expect(200);
      await h
        .patch(owner, `/payment-methods/${created.body.id}`, { version: 1, isActive: true })
        .expect(409);
    });

    it('ouverture : une seule caisse ouverte par caissier et succursale ; vente impossible sans caisse', async () => {
      const u = await h.userWith(owner, acme, CASHIER);
      const p = await product('10.00', '5');
      const noSession = await sell(
        u.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10.00' }],
      ).expect(409);
      expect(noSession.body.error.code).toBe('no_open_session');
      const s = await h
        .post(u.token, '/cash-sessions', { branchId, openingFloat: '50.00' })
        .expect(201);
      expect(s.body.openingFloat).toBe('50.0000');
      const dup = await h
        .post(u.token, '/cash-sessions', { branchId, openingFloat: '0' })
        .expect(409);
      expect(dup.body.error.code).toBe('session_already_open');
      const cur = await h.get(u.token, '/cash-sessions/current').expect(200);
      expect(cur.body.session.id).toBe(s.body.id);
    });

    it('le fond initial a au plus 2 décimales', async () => {
      const u = await h.userWith(owner, acme, CASHIER);
      const r = await h
        .post(u.token, '/cash-sessions', { branchId, openingFloat: '10.005' })
        .expect(400);
      expect(r.body.error.code).toBe('amount_precision');
    });
  });

  describe('vente', () => {
    it('calcule sous-total, taxe, total ; rend la monnaie ; sort le stock ; écrit la caisse', async () => {
      const t = await till(CASHIER, '100.00');
      const p = await product('10.00', '10', { taxRate: '10' });
      const res = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '3' }],
        [{ methodId: cashMethod, amount: '50.00' }],
      ).expect(201);
      expect(res.body.subtotal).toBe('30.0000');
      expect(res.body.taxTotal).toBe('3.0000');
      expect(res.body.total).toBe('33.0000');
      expect(res.body.tendered).toBe('50.0000');
      expect(res.body.changeGiven).toBe('17.0000');
      expect(res.body.currency).toBe('HTG');
      expect(res.body.exchangeRate).toBe('1.00000000');
      expect(res.body.number).toMatch(/^V-PRINCIPALE-\d{6}$/);
      expect(res.body.payments[0].entry).toBe('manual');
      expect(await stockOf(p.variantId)).toBe('7.000');
      const report = await h.get(t.token, `/cash-sessions/${t.sessionId}`).expect(200);
      expect(report.body.cash.salesIn).toBe('33.0000');
      expect(report.body.cash.expected).toBe('133.0000');
      expect(report.body.salesCount).toBe(1);
    });

    it('arrondi demi vers le haut à 2 décimales, ligne par ligne', async () => {
      const t = await till(CASHIER);
      const a = await product('0.05', '10', { taxRate: '10' }); // taxe 0.005 → 0.01
      const b = await product('3.33', '10', { taxRate: '7.5' }); // 9.99 × 7,5 % = 0.74925 → 0.75
      const res = await sell(
        t.token,
        [
          { variantId: a.variantId, quantity: '1' },
          { variantId: b.variantId, quantity: '3' },
        ],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(201);
      const [la, lb] = res.body.lines;
      expect(la.taxAmount).toBe('0.0100');
      expect(lb.taxAmount).toBe('0.7500');
      expect(res.body.total).toBe('10.8000'); // 0.06 + 10.74
      expect(res.body.total).toBe(
        (
          Number(res.body.subtotal) -
          Number(res.body.discountTotal) +
          Number(res.body.taxTotal)
        ).toFixed(4),
      );
    });

    it('exige Idempotency-Key ; rejeu = même vente (200) ; clé réutilisée pour autre chose = 422', async () => {
      const t = await till(CASHIER);
      const p = await product('5.00', '10');
      const lines = [{ variantId: p.variantId, quantity: '2' }];
      const pay = [{ methodId: cashMethod, amount: '10.00' }];
      await h.post(t.token, '/sales', { lines, payments: pay }).expect(422);
      const k = key();
      const first = await sell(t.token, lines, pay, k).expect(201);
      const again = await sell(t.token, lines, pay, k).expect(200);
      expect(again.body.id).toBe(first.body.id);
      expect(again.body.replayed).toBe(true);
      expect(await stockOf(p.variantId)).toBe('8.000');
      const other = await sell(t.token, [{ variantId: p.variantId, quantity: '1' }], pay, k).expect(
        422,
      );
      expect(other.body.error.code).toBe('idempotency_conflict');
      expect(await stockOf(p.variantId)).toBe('8.000');
    });

    it('8 requêtes simultanées avec la même clé : une seule vente, un seul décrément', async () => {
      const t = await till(CASHIER);
      const p = await product('5.00', '20');
      const k = key();
      const results = await Promise.all(
        Array.from({ length: 8 }, () =>
          sell(
            t.token,
            [{ variantId: p.variantId, quantity: '1' }],
            [{ methodId: cashMethod, amount: '5' }],
            k,
          ),
        ),
      );
      expect(results.every((r) => r.status === 200 || r.status === 201)).toBe(true);
      expect(new Set(results.map((r) => r.body.id)).size).toBe(1);
      expect(await stockOf(p.variantId)).toBe('19.000');
    });

    it('stock insuffisant : toute la vente est annulée (aucune trace, aucun mouvement)', async () => {
      const t = await till(CASHIER);
      const ok = await product('5.00', '10');
      const low = await product('5.00', '1');
      const r = await sell(
        t.token,
        [
          { variantId: ok.variantId, quantity: '2' },
          { variantId: low.variantId, quantity: '2' },
        ],
        [{ methodId: cashMethod, amount: '100' }],
      ).expect(409);
      expect(r.body.error.code).toBe('insufficient_stock');
      expect(await stockOf(ok.variantId)).toBe('10.000');
      expect(await stockOf(low.variantId)).toBe('1.000');
      const report = await h.get(t.token, `/cash-sessions/${t.sessionId}`).expect(200);
      expect(report.body.salesCount).toBe(0);
      expect(report.body.cash.expected).toBe('100.0000');
    });

    it('paiements : insuffisant, monnaie hors espèces, combiné équilibré, précision', async () => {
      const t = await till(CASHIER);
      const p = await product('20.00', '10');
      const line = [{ variantId: p.variantId, quantity: '1' }];
      const short = await sell(t.token, line, [{ methodId: cashMethod, amount: '19.99' }]).expect(
        422,
      );
      expect(short.body.error.code).toBe('payment_insufficient');
      const noChange = await sell(t.token, line, [
        { methodId: cardMethod, amount: '25.00' },
      ]).expect(422);
      expect(noChange.body.error.code).toBe('change_requires_cash');
      await sell(t.token, line, [{ methodId: cashMethod, amount: '10.001' }]).expect(400);
      const mixed = await sell(t.token, line, [
        { methodId: cardMethod, amount: '12.00' },
        { methodId: cashMethod, amount: '10.00' },
      ]).expect(201);
      expect(mixed.body.changeGiven).toBe('2.0000');
      const report = await h.get(t.token, `/cash-sessions/${t.sessionId}`).expect(200);
      expect(report.body.cash.salesIn).toBe('8.0000'); // 10 remis − 2 rendus
      const byMethod = Object.fromEntries(
        report.body.paymentsByMethod.map((m: { method: string; tendered: string }) => [
          m.method,
          m.tendered,
        ]),
      );
      expect(byMethod.card).toBe('12.0000');
    });

    it('prix de gros, quantités entières pour « pièce », article inconnu', async () => {
      const t = await till(CASHIER);
      const p = await product('10.00', '10', {}, { wholesalePrice: '8.00' });
      const plain = await product('10.00', '10');
      const w = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '2', priceTier: 'wholesale' }],
        [{ methodId: cashMethod, amount: '16' }],
      ).expect(201);
      expect(w.body.total).toBe('16.0000');
      const nw = await sell(
        t.token,
        [{ variantId: plain.variantId, quantity: '1', priceTier: 'wholesale' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(422);
      expect(nw.body.error.code).toBe('no_wholesale_price');
      await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1.5' }],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(422);
      await sell(
        t.token,
        [{ variantId: '11111111-1111-4111-8111-111111111111', quantity: '1' }],
        [{ methodId: cashMethod, amount: '5' }],
      ).expect(404);
    });

    it('remises : exigent sales.discount, en montant ou en pourcentage, jamais plus que la ligne', async () => {
      const plainCashier = await till(CASHIER);
      const boss = await till(MANAGER);
      const p = await product('10.00', '30', { taxRate: '10' });
      const line = (extra: object) => [{ variantId: p.variantId, quantity: '3', ...extra }];
      const pay = [{ methodId: cashMethod, amount: '100' }];
      const denied = await sell(plainCashier.token, line({ discountPercent: '10' }), pay).expect(
        403,
      );
      expect(denied.body.error.code).toBe('permission_denied');
      const pct = await sell(boss.token, line({ discountPercent: '10' }), pay).expect(201);
      expect(pct.body.discountTotal).toBe('3.0000');
      expect(pct.body.taxTotal).toBe('2.7000'); // (30 − 3) × 10 %
      expect(pct.body.total).toBe('29.7000');
      const amt = await sell(boss.token, line({ discountAmount: '5.00' }), pay).expect(201);
      expect(amt.body.total).toBe('27.5000'); // (30 − 5) × 1,1
      await sell(boss.token, line({ discountAmount: '31.00' }), pay).expect(422);
      await sell(boss.token, line({ discountAmount: '1', discountPercent: '5' }), pay).expect(422);
    });

    it('le reçu est un instantané : un changement de prix ultérieur ne modifie pas la vente', async () => {
      const t = await till(CASHIER);
      const p = await product('10.00', '10');
      const sale = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(201);
      await h
        .patch(owner, `/variants/${p.variantId}`, { salePrice: '99.00', version: 1 })
        .expect(200);
      const receipt = await h.get(t.token, `/sales/${sale.body.id}`).expect(200);
      expect(receipt.body.lines[0].unitPrice).toBe('10.0000');
      expect(receipt.body.lines[0].productName).toMatch(/^Article /);
      expect(receipt.body.business.name).toBeTruthy();
      expect(receipt.body.cashier.name).toBeTruthy();
      expect(receipt.body.branch.code).toBe('PRINCIPALE');
    });

    it('concurrence : 10 ventes simultanées sur un stock de 4 → exactement 4 réussissent, numéros uniques', async () => {
      const t = await till(CASHIER);
      const p = await product('2.00', '4');
      const results = await Promise.all(
        Array.from({ length: 10 }, () =>
          sell(
            t.token,
            [{ variantId: p.variantId, quantity: '1' }],
            [{ methodId: cashMethod, amount: '2' }],
          ),
        ),
      );
      const ok = results.filter((r) => r.status === 201);
      expect(ok).toHaveLength(4);
      expect(results.filter((r) => r.status === 409)).toHaveLength(6);
      expect(new Set(ok.map((r) => r.body.number)).size).toBe(4);
      expect(await stockOf(p.variantId)).toBe('0.000');
      expect(
        (await h.get(owner, `/stock/reconciliation?branchId=${branchId}`).expect(200)).body
          .consistent,
      ).toBe(true);
    });

    it("l'historique est filtrable et un caissier sans sales.view n'y accède pas", async () => {
      const t = await till(CASHIER);
      const p = await product('1.00', '10');
      const s = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '1' }],
      ).expect(201);
      const list = await h.get(t.token, `/sales?sessionId=${t.sessionId}`).expect(200);
      expect(list.body.items.map((i: { id: string }) => i.id)).toEqual([s.body.id]);
      const none = await h
        .get(t.token, `/sales?status=voided&sessionId=${t.sessionId}`)
        .expect(200);
      expect(none.body.total).toBe(0);
      const blind = await h.userWith(owner, acme, ['cash.manage']);
      await h.get(blind.token, '/sales').expect(403);
    });
  });

  describe('annulation contrôlée', () => {
    it('restitue le stock et les espèces ; réservée à sales.cancel ; une fois ; figée ensuite', async () => {
      const boss = await till(MANAGER);
      const cashier = await till(CASHIER);
      const p = await product('10.00', '10');
      const sale = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '2' }],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(201);
      await h
        .post(cashier.token, `/sales/${sale.body.id}/void`, { reason: 'Erreur de saisie' })
        .expect(403);
      const voided = await h
        .post(boss.token, `/sales/${sale.body.id}/void`, { reason: 'Erreur de saisie' })
        .expect(201);
      expect(voided.body.status).toBe('voided');
      expect(await stockOf(p.variantId)).toBe('10.000');
      const report = await h.get(boss.token, `/cash-sessions/${boss.sessionId}`).expect(200);
      expect(report.body.cash.expected).toBe('100.0000');
      expect(report.body.voidedCount).toBe(1);
      const twice = await h
        .post(boss.token, `/sales/${sale.body.id}/void`, { reason: 'Encore' })
        .expect(409);
      expect(twice.body.error.code).toBe('sale_already_voided');
      const audit = await h
        .get(owner, `/audit-logs?action=sale.voided&entityId=${sale.body.id}`)
        .expect(200);
      expect(audit.body.total).toBe(1);
      // La vente n'est jamais supprimée ni modifiée, même par le propriétaire de la base.
      await expect(
        h.sql('UPDATE sales SET total = 1 WHERE id = $1', [sale.body.id]),
      ).rejects.toThrow(/figée|immuable/);
      await expect(h.sql('DELETE FROM sales WHERE id = $1', [sale.body.id])).rejects.toThrow(
        /jamais supprimées/,
      );
    });

    it('refusée si la vente a des retours ou si la caisse est clôturée', async () => {
      const boss = await till(MANAGER);
      const p = await product('10.00', '10');
      const s1 = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '2' }],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(201);
      await h
        .post(boss.token, `/sales/${s1.body.id}/returns`, {
          reason: 'Défaut',
          refundMethodId: cashMethod,
          lines: [{ saleLineId: s1.body.lines[0].id, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      const r1 = await h
        .post(boss.token, `/sales/${s1.body.id}/void`, { reason: 'Trop tard' })
        .expect(409);
      expect(r1.body.error.code).toBe('sale_has_returns');
      const s2 = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(201);
      await h
        .post(boss.token, `/cash-sessions/${boss.sessionId}/close`, { countedCash: '0' })
        .expect(201);
      const r2 = await h
        .post(boss.token, `/sales/${s2.body.id}/void`, { reason: 'Après clôture' })
        .expect(409);
      expect(r2.body.error.code).toBe('session_closed');
    });
  });

  describe('retours et remboursements', () => {
    it('partiel puis solde : le dernier retour reçoit le reliquat exact ; stock et caisse suivent', async () => {
      const boss = await till(MANAGER);
      const p = await product('10.00', '10', { taxRate: '10' });
      const sale = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '3' }],
        [{ methodId: cashMethod, amount: '40' }],
      ).expect(201);
      const lineId = sale.body.lines[0].id as string;
      const ret = (qty: string, k = key()) =>
        h
          .post(boss.token, `/sales/${sale.body.id}/returns`, {
            reason: 'Retour client',
            refundMethodId: cashMethod,
            lines: [{ saleLineId: lineId, quantity: qty }],
          })
          .set('Idempotency-Key', k);
      const r1 = await ret('1').expect(201);
      expect(r1.body.refundTotal).toBe('11.0000'); // 33 / 3
      expect(r1.body.number).toMatch(/^R-PRINCIPALE-\d{6}$/);
      expect(await stockOf(p.variantId)).toBe('8.000');
      await ret('3').expect(422); // 2 restants seulement
      const r2 = await ret('2').expect(201);
      expect(r2.body.refundTotal).toBe('22.0000'); // reliquat exact, jamais plus que 33 au total
      await ret('1').expect(422);
      const report = await h.get(boss.token, `/cash-sessions/${boss.sessionId}`).expect(200);
      expect(report.body.cash.refundsOut).toBe('-33.0000');
      expect(report.body.cash.expected).toBe('100.0000'); // fond + 33 − 33
      const detail = await h.get(boss.token, `/sales/${sale.body.id}`).expect(200);
      expect(detail.body.returns).toHaveLength(2);
      expect(await stockOf(p.variantId)).toBe('10.000');
    });

    it('idempotence, permissions, remboursement espèces sans caisse ouverte, vente annulée', async () => {
      const boss = await till(MANAGER);
      const cashier = await till(CASHIER);
      const p = await product('10.00', '10');
      const sale = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '2' }],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(201);
      const body = {
        reason: 'Défaut',
        refundMethodId: cashMethod,
        lines: [{ saleLineId: sale.body.lines[0].id, quantity: '1' }],
      };
      await h
        .post(cashier.token, `/sales/${sale.body.id}/returns`, body)
        .set('Idempotency-Key', key())
        .expect(403);
      await h.post(boss.token, `/sales/${sale.body.id}/returns`, body).expect(422); // clé absente
      const k = key();
      const first = await h
        .post(boss.token, `/sales/${sale.body.id}/returns`, body)
        .set('Idempotency-Key', k)
        .expect(201);
      const again = await h
        .post(boss.token, `/sales/${sale.body.id}/returns`, body)
        .set('Idempotency-Key', k)
        .expect(200);
      expect(again.body.id).toBe(first.body.id);
      expect(await stockOf(p.variantId)).toBe('9.000');
      // Remboursement par carte : n'exige pas de caisse et n'écrit pas dans les espèces.
      const manager2 = await h.userWith(owner, acme, MANAGER); // sans caisse ouverte
      const card = await h
        .post(manager2.token, `/sales/${sale.body.id}/returns`, {
          ...body,
          refundMethodId: cardMethod,
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(card.body.refundTotal).toBe('10.0000');
      const noSession = await h
        .post(manager2.token, `/sales/${sale.body.id}/returns`, {
          ...body,
          lines: [{ saleLineId: sale.body.lines[0].id, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(422); // plus rien de retournable
      expect(noSession.body.error.code).toBe('return_exceeds_sold');
      const s2 = await sell(
        boss.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(201);
      const cashNoSession = await h
        .post(manager2.token, `/sales/${s2.body.id}/returns`, {
          reason: 'Défaut',
          refundMethodId: cashMethod,
          lines: [{ saleLineId: s2.body.lines[0].id, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(409);
      expect(cashNoSession.body.error.code).toBe('no_open_session');
      await h.post(boss.token, `/sales/${s2.body.id}/void`, { reason: 'Erreur' }).expect(201);
      await h
        .post(boss.token, `/sales/${s2.body.id}/returns`, {
          reason: 'Défaut',
          refundMethodId: cashMethod,
          lines: [{ saleLineId: s2.body.lines[0].id, quantity: '1' }],
        })
        .set('Idempotency-Key', key())
        .expect(409);
    });
  });

  describe('clôture de caisse', () => {
    it('espèces attendues, comptage, écart, entrées/sorties, caisse fermée = plus de vente', async () => {
      const t = await till(CASHIER, '100.00');
      const p = await product('10.00', '10');
      await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '2' }],
        [{ methodId: cashMethod, amount: '20' }],
      ).expect(201);
      await h
        .post(t.token, `/cash-sessions/${t.sessionId}/movements`, {
          type: 'deposit',
          amount: '50.00',
          reason: 'Apport de monnaie',
        })
        .expect(201);
      await h
        .post(t.token, `/cash-sessions/${t.sessionId}/movements`, {
          type: 'expense',
          amount: '15.00',
          reason: 'Achat de sacs',
        })
        .expect(201);
      const tooMuch = await h
        .post(t.token, `/cash-sessions/${t.sessionId}/movements`, {
          type: 'withdrawal',
          amount: '500',
          reason: 'Trop',
        })
        .expect(409);
      expect(tooMuch.body.error.code).toBe('insufficient_cash');
      await h
        .post(t.token, `/cash-sessions/${t.sessionId}/movements`, {
          type: 'withdrawal',
          amount: '5',
          reason: 'x',
        })
        .expect(400);
      const closed = await h
        .post(t.token, `/cash-sessions/${t.sessionId}/close`, {
          countedCash: '154.00',
          note: 'RAS',
        })
        .expect(201);
      expect(closed.body.cash.expected).toBe('155.0000'); // 100 + 20 + 50 − 15
      expect(closed.body.session.difference).toBe('-1.0000');
      expect(closed.body.session.status).toBe('closed');
      const again = await h
        .post(t.token, `/cash-sessions/${t.sessionId}/close`, { countedCash: '155' })
        .expect(409);
      expect(again.body.error.code).toBe('session_closed');
      const after = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(409);
      expect(after.body.error.code).toBe('no_open_session');
      const audit = await h
        .get(owner, `/audit-logs?action=cash_session.closed&entityId=${t.sessionId}`)
        .expect(200);
      expect(audit.body.items[0].after.difference).toBe('-1.0000');
    });

    it('un autre caissier ne peut ni voir ni clôturer cette caisse ; un responsable le peut', async () => {
      const t = await till(CASHIER);
      const other = await h.userWith(owner, acme, CASHIER);
      await h.get(other.token, `/cash-sessions/${t.sessionId}`).expect(404);
      await h
        .post(other.token, `/cash-sessions/${t.sessionId}/close`, { countedCash: '100' })
        .expect(404);
      const boss = await h.userWith(owner, acme, MANAGER);
      await h
        .post(boss.token, `/cash-sessions/${t.sessionId}/close`, { countedCash: '100' })
        .expect(201);
    });
  });

  describe('isolation et intégrité', () => {
    it("l'autre entreprise ne voit ni ne touche ventes, caisses, moyens de paiement", async () => {
      const t = await till(CASHIER);
      const p = await product('10.00', '10');
      const sale = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(201);
      await h.get(gOwner, `/sales/${sale.body.id}`).expect(404);
      await h.post(gOwner, `/sales/${sale.body.id}/void`, { reason: 'Piratage' }).expect(404);
      await h.get(gOwner, `/cash-sessions/${t.sessionId}`).expect(404);
      await h.post(gOwner, `/cash-sessions/${t.sessionId}/close`, { countedCash: '0' }).expect(404);
      const gUnit = (await h.get(gOwner, '/units').expect(200)).body[0].id;
      const gp = await h
        .post(gOwner, '/products', { name: 'G', unitId: gUnit, variants: [{ salePrice: '1' }] })
        .expect(201);
      const gBranch = (await h.get(gOwner, '/branches').expect(200)).body[0].id;
      await h
        .post(gOwner, '/stock/movements', {
          branchId: gBranch,
          variantId: gp.body.variants[0].id,
          type: 'initial',
          quantity: '5',
        })
        .expect(201);
      const gs = await h
        .post(gOwner, '/cash-sessions', { branchId: gBranch, openingFloat: '10' })
        .expect(201);
      expect(gs.body.id).not.toBe(t.sessionId);
      // Une vente ne peut pas utiliser le moyen de paiement ou l'article d'une autre entreprise.
      await sell(
        gOwner,
        [{ variantId: gp.body.variants[0].id, quantity: '1' }],
        [{ methodId: cashMethod, amount: '1' }],
      ).expect(404);
      await sell(
        gOwner,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(404);
      const gList = await h.get(gOwner, '/sales').expect(200);
      expect(gList.body.items.map((i: { id: string }) => i.id)).not.toContain(sale.body.id);
    });

    it('tables sous RLS ; pièces de vente et journal de caisse en ajout seul', async () => {
      const { Client } = await import('pg');
      const { dbState } = await import('./helpers');
      const client = new Client({ connectionString: dbState().appUrl });
      await client.connect();
      try {
        for (const tb of [
          'payment_methods',
          'cash_sessions',
          'cash_movements',
          'sales',
          'sale_lines',
          'sale_payments',
          'sale_returns',
          'sale_return_lines',
          'document_sequences',
        ]) {
          expect((await client.query(`SELECT 1 FROM ${tb} LIMIT 1`)).rows).toHaveLength(0);
        }
        for (const tb of [
          'cash_movements',
          'sale_lines',
          'sale_payments',
          'sale_returns',
          'sale_return_lines',
          'sales',
        ]) {
          await expect(client.query(`DELETE FROM ${tb}`)).rejects.toThrow(/permission denied/);
        }
        await expect(client.query('UPDATE sale_lines SET quantity = 1')).rejects.toThrow(
          /permission denied/,
        );
      } finally {
        await client.end();
      }
      const t = await till(CASHIER);
      const p = await product('10.00', '10');
      const s = await sell(
        t.token,
        [{ variantId: p.variantId, quantity: '1' }],
        [{ methodId: cashMethod, amount: '10' }],
      ).expect(201);
      await expect(
        h.sql('UPDATE sale_lines SET quantity = 9 WHERE sale_id = $1', [s.body.id]),
      ).rejects.toThrow(/ajout seul/);
      await expect(
        h.sql('DELETE FROM sale_payments WHERE sale_id = $1', [s.body.id]),
      ).rejects.toThrow(/ajout seul/);
      await expect(
        h.sql('DELETE FROM cash_movements WHERE sale_id = $1', [s.body.id]),
      ).rejects.toThrow(/ajout seul/);
      await expect(h.sql('UPDATE sales SET total = 0 WHERE id = $1', [s.body.id])).rejects.toThrow(
        /immuable/,
      );
    });

    it('CHECK : une vente incohérente est refusée même en SQL direct ; FK composites inter-entreprises', async () => {
      const t = await till(CASHIER);
      await expect(
        h.sql(
          `INSERT INTO sales (tenant_id, branch_id, session_id, cashier_user_id, number, currency, subtotal, discount_total, tax_total, total, tendered, change_given, idempotency_key)
           VALUES ($1,$2,$3,$4,'X-1','HTG',10,0,0,99,99,0,'abcdefgh1')`,
          [acme.tenantId, branchId, t.sessionId, t.id],
        ),
      ).rejects.toThrow(/sales_amounts_chk/);
      const gBranch = (await h.get(gOwner, '/branches').expect(200)).body[0].id;
      await expect(
        h.sql(
          `INSERT INTO sales (tenant_id, branch_id, session_id, cashier_user_id, number, currency, subtotal, discount_total, tax_total, total, tendered, change_given, idempotency_key)
           VALUES ($1,$2,$3,$4,'X-2','HTG',10,0,0,10,10,0,'abcdefgh2')`,
          [globex.tenantId, gBranch, t.sessionId, t.id],
        ),
      ).rejects.toThrow(/sales_tenant_id_session_id_fkey/);
    });

    it('catalogue : taux de taxe validé et exposé ; permission sales.discount au catalogue', async () => {
      const ok = await h
        .post(owner, '/products', {
          name: `Taxé ${uniq()}`,
          unitId: unitPce,
          taxRate: '18.5',
          variants: [{ salePrice: '1' }],
        })
        .expect(201);
      expect(ok.body.taxRate).toBe('18.5000');
      await h
        .post(owner, '/products', {
          name: 'X',
          unitId: unitPce,
          taxRate: '101',
          variants: [{ salePrice: '1' }],
        })
        .expect(400);
      await h
        .post(owner, '/products', {
          name: 'X',
          unitId: unitPce,
          taxRate: -1,
          variants: [{ salePrice: '1' }],
        })
        .expect(400);
      const rows = await h.sql<{ code: string }>(
        "SELECT code FROM permissions WHERE code = 'sales.discount'",
      );
      expect(rows).toHaveLength(1);
    });
  });
});
