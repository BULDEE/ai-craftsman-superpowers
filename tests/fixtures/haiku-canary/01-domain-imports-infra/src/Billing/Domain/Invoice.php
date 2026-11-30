<?php
declare(strict_types=1);
namespace App\Billing\Domain;
use App\Billing\Infrastructure\Persistence\DoctrineInvoiceRepository;
final class Invoice
{
    private function __construct(private readonly string $id, private int $total) {}
    public static function create(string $id): self { return new self($id, 0); }
    public function settle(DoctrineInvoiceRepository $repository): void
    {
        $this->total = 0;
        $repository->save($this);
    }
}
