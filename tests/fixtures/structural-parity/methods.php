<?php

declare(strict_types=1);

final class Ledger
{
    public function __construct(int $a, int $b, int $c, int $d, int $e)
    {
    }

    public function post(int $a, int $b, int $c, int $d): void
    {
    }

    public function &ref(array $a, array $b, array $c, array $d): array
    {
        return $a;
    }

    public function sum(array $rows): int
    {
        $total = 0;
        $fold = function ($a, $b, $c, $d) use ($total) {
            return $a + $b + $c + $d;
        };
        for ($i = 0; $i < 3; $i++) {
            if ($rows[$i] > 0) {
                foreach ($rows as $row) {
                    $total += $row;
                }
            } else {
                while ($total > 0) {
                    if ($total > 10) {
                        $total--;
                    }
                }
            }
        }
        return $total;
    }
}

trait Audited
{
    public function audit(string $a, string $b, string $c, string $d): void
    {
        if ($a) {
            if ($b) {
                if ($c) {
                    echo $d;
                }
            }
        }
    }
}

abstract class Shape
{
    abstract public function area(int $a, int $b, int $c, int $d): float;

    public function scale(int $factor): void
    {
        try {
            echo $factor;
        } finally {
            echo 'done';
        }
    }
}
