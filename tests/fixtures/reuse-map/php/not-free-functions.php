<?php

declare(strict_types=1);

abstract class NotFreeFunctions
{
    public function save(): void
    {
    }

    private static function create(): self
    {
        return new static();
    }

    abstract protected function close(): void;

    final public function lock(): void
    {
        $closure = function ($x) {
            return $x;
        };
        $arrow = fn($x) => $x;
        function_exists('x');
        // function commented()
    }

    /**
     * function in_docblock()
     */
    public function documented(): void
    {
    }
}
