<?php

declare(strict_types=1);

function format_money(int $cents): string
{
    return (string) $cents;
}

function &registry(): array
{
    static $items = [];

    return $items;
}

function spaced_name ($x)
{
    return $x;
}

FUNCTION Upper_Keyword()
{
    return 1;
}

function multi_line(
    int $first,
    int $second,
): int {
    return $first + $second;
}

if (!function_exists('guarded')) {
    function guarded(): void
    {
    }
}

namespace App\Util {
    function in_block(): void
    {
    }
}
