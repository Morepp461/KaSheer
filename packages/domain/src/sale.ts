import { addMoney, money, type Money } from "./money";
import type { ProductId } from "./product";

export interface SaleLineInput {
  readonly productId: ProductId;
  readonly description: string;
  readonly quantity: number;
  readonly unitPrice: Money;
}

export interface SaleLine extends SaleLineInput {
  readonly lineTotal: Money;
}

export interface SaleDraft {
  readonly currency: string;
  readonly lines: readonly SaleLineInput[];
}

export interface SaleTotals {
  readonly subtotal: Money;
  readonly total: Money;
}

export function calculateSale(draft: SaleDraft): { lines: readonly SaleLine[]; totals: SaleTotals } {
  if (draft.lines.length === 0) throw new Error("A sale must contain at least one line.");
  const currency = money(0, draft.currency).currency;

  const lines = draft.lines.map((line): SaleLine => {
    if (!Number.isSafeInteger(line.quantity) || line.quantity <= 0) {
      throw new Error("Quantity must be a positive safe integer.");
    }
    if (!line.description.trim()) throw new Error("Sale line description cannot be empty.");
    if (line.unitPrice.currency !== currency) {
      throw new Error("All sale lines must use the sale currency.");
    }
    if (line.unitPrice.amount < 0) throw new Error("Unit price cannot be negative.");
    const amount = line.unitPrice.amount * line.quantity;
    if (!Number.isSafeInteger(amount)) throw new Error("Sale line total overflow.");
    return Object.freeze({
      ...line,
      description: line.description.trim(),
      lineTotal: money(amount, currency)
    });
  });

  const subtotal = lines.reduce((sum, line) => addMoney(sum, line.lineTotal), money(0, currency));
  return Object.freeze({ lines: Object.freeze(lines), totals: Object.freeze({ subtotal, total: subtotal }) });
}
