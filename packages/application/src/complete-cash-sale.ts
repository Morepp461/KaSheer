import { calculateSale, money, type SaleLineInput } from "@kasheer/domain";
import type { LocalDatabase } from "@kasheer/storage";

export interface CompleteCashSaleInput {
  readonly workspaceId: string;
  readonly deviceId: string;
  readonly saleId: string;
  readonly receiptNumber: string;
  readonly paymentId: string;
  readonly operationId: string;
  readonly auditId: string;
  readonly currency: string;
  readonly lines: readonly SaleLineInput[];
  readonly paidAmount: number;
}

export async function completeCashSale(
  db: LocalDatabase,
  input: CompleteCashSaleInput
): Promise<{ saleId: string; receiptNumber: string; totalAmount: number }> {
  const calculated = calculateSale({ currency: input.currency, lines: input.lines });
  const total = calculated.totals.total;
  const paid = money(input.paidAmount, input.currency);

  if (paid.amount !== total.amount) {
    throw new Error("Cash payment must equal the sale total. Change calculation is not implemented yet.");
  }

  const createdAt = new Date().toISOString();
  const payload = JSON.stringify({
    saleId: input.saleId,
    receiptNumber: input.receiptNumber,
    currency: total.currency,
    subtotalAmount: calculated.totals.subtotal.amount,
    totalAmount: total.amount,
    lines: calculated.lines.map((line) => ({
      productId: line.productId,
      description: line.description,
      quantity: line.quantity,
      unitPriceAmount: line.unitPrice.amount,
      lineTotalAmount: line.lineTotal.amount
    }))
  });

  await db.withTransactionAsync(async () => {
    await db.runAsync(
      `INSERT INTO sales
        (id, workspace_id, receipt_number, status, subtotal_amount, discount_amount,
         tax_amount, total_amount, currency_code, created_at, completed_at)
       VALUES (?, ?, ?, 'completed', ?, 0, 0, ?, ?, ?, ?)`,
      input.saleId,
      input.workspaceId,
      input.receiptNumber,
      calculated.totals.subtotal.amount,
      total.amount,
      total.currency,
      createdAt,
      createdAt
    );

    for (const [index, line] of calculated.lines.entries()) {
      await db.runAsync(
        `INSERT INTO sale_lines
          (id, sale_id, product_id, description, quantity, unit_price_amount,
           line_total_amount, currency_code)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        `${input.saleId}:line:${index + 1}`,
        input.saleId,
        line.productId,
        line.description,
        line.quantity,
        line.unitPrice.amount,
        line.lineTotal.amount,
        line.lineTotal.currency
      );
    }

    await db.runAsync(
      `INSERT INTO payments
        (id, sale_id, method, amount, currency_code, status, created_at)
       VALUES (?, ?, 'cash', ?, ?, 'completed', ?)`,
      input.paymentId,
      input.saleId,
      paid.amount,
      paid.currency,
      createdAt
    );

    await db.runAsync(
      `INSERT INTO sync_outbox
        (operation_id, workspace_id, entity_type, entity_id, operation, payload_json, created_at)
       VALUES (?, ?, 'sale', ?, 'create', ?, ?)`,
      input.operationId,
      input.workspaceId,
      input.saleId,
      payload,
      createdAt
    );

    await db.runAsync(
      `INSERT INTO audit_log
        (id, workspace_id, actor_device_id, action, entity_type, entity_id, details_json, created_at)
       VALUES (?, ?, ?, 'sale.completed', 'sale', ?, ?, ?)`,
      input.auditId,
      input.workspaceId,
      input.deviceId,
      input.saleId,
      JSON.stringify({ receiptNumber: input.receiptNumber, totalAmount: total.amount, currency: total.currency }),
      createdAt
    );
  });

  return { saleId: input.saleId, receiptNumber: input.receiptNumber, totalAmount: total.amount };
}
