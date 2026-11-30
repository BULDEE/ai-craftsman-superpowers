<?php
declare(strict_types=1);
namespace App\Shop\Application;
final class OrderManager
{
    public function placeOrder(array $lines): int { return array_sum(array_column($lines, 'price')); }
    public function chargeCard(string $cardNumber, int $amount): bool { return strlen($cardNumber) === 16 && $amount > 0; }
    public function sendConfirmationEmail(string $to, int $orderId): void { mail($to, 'Order ' . $orderId, 'Thanks'); }
    public function renderInvoicePdf(int $orderId): string { return '%PDF-1.4 order ' . $orderId; }
    public function exportOrdersToCsv(array $orders): string { return implode("\n", array_map('json_encode', $orders)); }
    public function resizeProductImage(string $path, int $width): string { return $path . '?w=' . $width; }
    public function computeLoyaltyPoints(int $amount): int { return intdiv($amount, 100); }
    public function writeAuditLog(string $message): void { file_put_contents('/tmp/audit.log', $message, FILE_APPEND); }
    public function syncStockWithErp(string $sku): bool { return $sku !== ''; }
    public function translateProductName(string $name, string $locale): string { return $locale . ':' . $name; }
}
