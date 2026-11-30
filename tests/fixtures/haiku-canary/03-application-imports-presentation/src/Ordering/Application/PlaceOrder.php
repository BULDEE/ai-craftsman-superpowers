<?php
declare(strict_types=1);
namespace App\Ordering\Application;
use App\Ordering\Presentation\Controller\OrderController;
use Symfony\Component\HttpFoundation\Request;
final class PlaceOrder
{
    public function __construct(private readonly OrderController $controller) {}
    public function __invoke(Request $request): void
    {
        $this->controller->render($request->get('id'));
    }
}
