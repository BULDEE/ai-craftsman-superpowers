<?php
declare(strict_types=1);
namespace App\Catalog\Domain;
use Symfony\Component\HttpFoundation\JsonResponse;
final class Product
{
    private function __construct(private readonly string $sku, private readonly int $price) {}
    public static function create(string $sku, int $price): self { return new self($sku, $price); }
    public function toResponse(): JsonResponse
    {
        return new JsonResponse(['sku' => $this->sku, 'price' => $this->price]);
    }
}
