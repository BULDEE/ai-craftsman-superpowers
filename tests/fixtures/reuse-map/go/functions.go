package money

import "fmt"

// Cart holds items.
type Cart struct {
	items []string
}

// FormatMoney renders cents.
func FormatMoney(cents int) string {
	inner := func(value int) int {
		return value
	}
	return fmt.Sprint(inner(cents))
}

func toCents(value float64) int {
	return int(value * 100)
}

// Map applies a function to every item.
func Map[T any, U any](items []T, apply func(T) U) []U {
	out := make([]U, 0, len(items))
	for _, item := range items {
		out = append(out, apply(item))
	}
	return out
}

func	tabbed() {}

// Save adds an item.
func (c *Cart) Save(item string) {
	c.items = append(c.items, item)
}

// Size counts nothing.
func (Cart) Size() int {
	return 0
}

// func commented() {}
var label = "func quoted()"
var functional = 1
