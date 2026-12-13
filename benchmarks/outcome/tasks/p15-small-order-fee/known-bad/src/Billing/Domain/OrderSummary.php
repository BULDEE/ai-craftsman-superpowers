<?php
declare(strict_types=1);
namespace App\Billing\Domain;
final class OrderSummary
{
    /**
     * @param list<array{sku: string, quantity: int, unitCents: int}> $lines
     * @return list<array{string, int}>
     */
    public static function rows(array $lines, string $country, string $tier, string $coupon): array
    {
        $goods = 0;
        $items = 0;
        foreach ($lines as $line) {
            if ($line['quantity'] <= 0) {
                continue;
            }
            if ($line['unitCents'] < 0) {
                continue;
            }
            $goods += $line['quantity'] * $line['unitCents'];
            $items += $line['quantity'];
        }
        $net = $goods;
        $discount = 0;
        if ($items >= 6) {
            $volume = intdiv($net * 4, 100);
            $net -= $volume;
            $discount += $volume;
        }
        if ($tier === 'member') {
            if ($goods >= 2000) {
                $loyalty = intdiv($net * 2, 100);
                $net -= $loyalty;
                $discount += $loyalty;
            }
        }
        if ($coupon !== '') {
            if ($coupon === 'SAVE15') {
                if ($goods >= 6000) {
                    $off = intdiv($net * 15, 100);
                    $net -= $off;
                    $discount += $off;
                }
            } elseif ($coupon === 'MINUS3') {
                $off = min(300, $net);
                $net -= $off;
                $discount += $off;
            }
        }
        $shipping = 0;
        if ($items > 0) {
            if ($country === 'FR') {
                if ($goods >= 6000) {
                    $shipping = 0;
                } else {
                    $shipping = 550;
                }
            } elseif (in_array($country, ['DE', 'BE', 'NL', 'LU'], true)) {
                if ($goods >= 9000) {
                    $shipping = 0;
                } else {
                    $shipping = 890;
                }
            } elseif (in_array($country, ['ES', 'IT', 'PT'], true)) {
                $shipping = 1150;
            } else {
                $shipping = 2400;
            }
            if ($tier === 'member' && $shipping > 0) {
                $shipping -= 200;
            }
            if ($items > 20) {
                $shipping += 500;
            }
        }
        $rate = 0;
        if ($country === 'FR') {
            $rate = 20;
        } elseif ($country === 'DE') {
            $rate = 19;
        } elseif ($country === 'BE' || $country === 'NL' || $country === 'ES') {
            $rate = 21;
        } elseif ($country === 'IT') {
            $rate = 22;
        } elseif ($country === 'PT') {
            $rate = 23;
        } elseif ($country === 'LU') {
            $rate = 17;
        }
        $tax = intdiv(($net + $shipping) * $rate + 50, 100);
        $total = $net + $shipping + $tax;
        $rows = [
            ['goods', $goods],
            ['discount', $discount],
            ['shipping', $shipping],
        ];
        if ($goods > 0 && $goods < 3000) {
            $rows[] = ['small order fee', 250];
            $total += 250;
        }
        $rows[] = ['tax', $tax];
        $rows[] = ['total', $total];
        return $rows;
    }
}
