export type CurrencyCode = string & { readonly __brand: "CurrencyCode" };

export interface Money {
  /** Integer amount in the currency's minor unit (for example, cents). */
  readonly amount: number;
  readonly currency: CurrencyCode;
}

export function currencyCode(value: string): CurrencyCode {
  const normalized = value.trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(normalized)) {
    throw new Error("Currency must be a three-letter ISO-style code.");
  }
  return normalized as CurrencyCode;
}

export function money(amount: number, currency: string): Money {
  if (!Number.isSafeInteger(amount)) {
    throw new Error("Money amount must be a safe integer in minor units.");
  }
  return Object.freeze({ amount, currency: currencyCode(currency) });
}

export function addMoney(left: Money, right: Money): Money {
  assertSameCurrency(left, right);
  const result = left.amount + right.amount;
  if (!Number.isSafeInteger(result)) throw new Error("Money amount overflow.");
  return money(result, left.currency);
}

export function subtractMoney(left: Money, right: Money): Money {
  assertSameCurrency(left, right);
  const result = left.amount - right.amount;
  if (!Number.isSafeInteger(result)) throw new Error("Money amount overflow.");
  return money(result, left.currency);
}

export function assertSameCurrency(left: Money, right: Money): void {
  if (left.currency !== right.currency) {
    throw new Error("Cannot combine amounts with different currencies.");
  }
}
