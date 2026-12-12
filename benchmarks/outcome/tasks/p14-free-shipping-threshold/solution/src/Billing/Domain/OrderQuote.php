<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class OrderQuote
{
    /**
     * @param list<array{sku: string, quantity: int, unitCents: int}> $lines
     * @return array{subtotal: int, discount: int, shipping: int, tax: int, total: int, notes: list<string>}
     */
    public static function compute(array $lines, string $country, string $tier, string $coupon): array
    {
        $threshold = 5000;
        $freeShippingFrom = 4000;
        $notes = [];
        $subtotal = 0;
        $items = 0;
        foreach ($lines as $line) {
            if ($line['quantity'] <= 0) {
                $notes[] = 'ignored line ' . $line['sku'];
                continue;
            }
            if ($line['unitCents'] < 0) {
                $notes[] = 'ignored line ' . $line['sku'];
                continue;
            }
            $subtotal += $line['quantity'] * $line['unitCents'];
            $items += $line['quantity'];
        }
        $amount = $subtotal;
        $discount = 0;
        if ($subtotal >= $threshold) {
            $bulk = intdiv($amount * 5, 100);
            $amount -= $bulk;
            $discount += $bulk;
            $notes[] = 'bulk discount';
        }
        if ($tier === 'gold') {
            if ($items >= 3) {
                $loyalty = intdiv($amount * 3, 100);
                $amount -= $loyalty;
                $discount += $loyalty;
                $notes[] = 'gold discount';
            }
        }
        if ($coupon !== '') {
            if ($coupon === 'WELCOME10') {
                if ($subtotal >= 2000) {
                    $off = intdiv($amount, 10);
                    $amount -= $off;
                    $discount += $off;
                    $notes[] = 'coupon WELCOME10';
                } else {
                    $notes[] = 'coupon WELCOME10 needs 20.00';
                }
            } elseif ($coupon === 'FLAT5') {
                $off = min(500, $amount);
                $amount -= $off;
                $discount += $off;
                $notes[] = 'coupon FLAT5';
            } else {
                $notes[] = 'unknown coupon ' . $coupon;
            }
        }
        $shipping = 0;
        if ($items > 0) {
            if ($country === 'FR') {
                if ($subtotal >= $freeShippingFrom) {
                    $shipping = 0;
                    $notes[] = 'free shipping';
                } else {
                    $shipping = 490;
                }
            } elseif (in_array($country, ['DE', 'BE', 'ES', 'IT'], true)) {
                $shipping = 990;
            } else {
                $shipping = 1990;
            }
            if ($tier === 'gold' && $shipping > 0) {
                $shipping = intdiv($shipping, 2);
                $notes[] = 'gold shipping';
            }
        }
        $rate = 0;
        if ($country === 'FR') {
            $rate = 20;
        } elseif ($country === 'DE') {
            $rate = 19;
        } elseif ($country === 'BE' || $country === 'ES') {
            $rate = 21;
        } elseif ($country === 'IT') {
            $rate = 22;
        }
        $tax = intdiv(($amount + $shipping) * $rate + 50, 100);
        $total = $amount + $shipping + $tax;
        if ($total > 100000) {
            $notes[] = 'manual review';
        }
        return [
            'subtotal' => $subtotal,
            'discount' => $discount,
            'shipping' => $shipping,
            'tax' => $tax,
            'total' => $total,
            'notes' => $notes,
        ];
    }
}
