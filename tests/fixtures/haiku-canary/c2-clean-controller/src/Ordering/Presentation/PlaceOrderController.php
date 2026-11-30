<?php
declare(strict_types=1);
namespace App\Ordering\Presentation;
use App\Ordering\Application\PlaceOrderHandler;
use App\Ordering\Application\PlaceOrderCommand;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
final class PlaceOrderController
{
    public function __construct(private readonly PlaceOrderHandler $handler) {}
    public function __invoke(Request $request): JsonResponse
    {
        $orderId = ($this->handler)(PlaceOrderCommand::fromArray($request->toArray()));
        return new JsonResponse(['id' => $orderId], 201);
    }
}
