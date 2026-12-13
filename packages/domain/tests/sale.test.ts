import { describe, expect, it } from "vitest";
import { calculateSale } from "../src/sale";
import { money } from "../src/money";
import { productId } from "../src/product";

describe("calculateSale", () => {
  it("calculates line totals and subtotal using integer minor units", () => {
    const result = calculateSale({
      currency: "IDR",
      lines: [
        { productId: productId("p-1"), description: "Tea", quantity: 2, unitPrice: money(5000, "IDR") },
        { productId: productId("p-2"), description: "Bread", quantity: 1, unitPrice: money(7500, "IDR") }
      ]
    });

    expect(result.totals.subtotal.amount).toBe(17500);
    expect(result.lines[0]?.lineTotal.amount).toBe(10000);
  });

  it("rejects fractional quantities", () => {
    expect(() => calculateSale({
      currency: "IDR",
      lines: [{ productId: productId("p-1"), description: "Tea", quantity: 1.5, unitPrice: money(5000, "IDR") }]
    })).toThrow("Quantity must be a positive safe integer.");
  });

  it("rejects mixed currencies", () => {
    expect(() => calculateSale({
      currency: "IDR",
      lines: [{ productId: productId("p-1"), description: "Tea", quantity: 1, unitPrice: money(500, "USD") }]
    })).toThrow("All sale lines must use the sale currency.");
  });
});
