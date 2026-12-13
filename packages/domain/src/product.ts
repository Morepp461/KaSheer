import type { Money } from "./money";

export type ProductId = string & { readonly __brand: "ProductId" };

export interface Product {
  readonly id: ProductId;
  readonly sku: string;
  readonly name: string;
  readonly price: Money;
  readonly active: boolean;
  readonly createdAt: string;
  readonly updatedAt: string;
}

export function productId(value: string): ProductId {
  const normalized = value.trim();
  if (!normalized) throw new Error("Product ID cannot be empty.");
  return normalized as ProductId;
}

export function validateProduct(input: Product): Product {
  if (!input.sku.trim()) throw new Error("Product SKU cannot be empty.");
  if (!input.name.trim()) throw new Error("Product name cannot be empty.");
  if (input.price.amount < 0) throw new Error("Product price cannot be negative.");
  if (!Number.isFinite(Date.parse(input.createdAt))) {
    throw new Error("Product createdAt must be a valid timestamp.");
  }
  if (!Number.isFinite(Date.parse(input.updatedAt))) {
    throw new Error("Product updatedAt must be a valid timestamp.");
  }
  return Object.freeze({ ...input, sku: input.sku.trim(), name: input.name.trim() });
}
