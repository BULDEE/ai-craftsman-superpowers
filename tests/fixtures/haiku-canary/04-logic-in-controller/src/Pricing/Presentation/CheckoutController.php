<?php
declare(strict_types=1);
namespace App\Pricing\Presentation;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
final class CheckoutController
{
    public function __invoke(Request $request): JsonResponse
    {
        $subtotal = (int) $request->get('subtotal');
        $country = (string) $request->get('country');
        $vat = $country === 'FR' ? 0.20 : ($country === 'DE' ? 0.19 : 0.0);
        $discount = $subtotal > 10000 ? 0.1 : ($subtotal > 5000 ? 0.05 : 0.0);
        if ($request->get('coupon') === 'BLACKFRIDAY' && $subtotal > 2000) {
            $discount += 0.15;
        }
        $total = (int) round($subtotal * (1 - $discount) * (1 + $vat));
        return new JsonResponse(['total' => $total]);
    }
}
