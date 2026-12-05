package money

import "fmt"

type Cart struct {
	items []string
}

func FormatMoney(cents int) string {
	inner := func(value int) int {
		return value
	}
	return fmt.Sprint(inner(cents))
}

func toCents(value float64) int {
	return int(value * 100)
}

func Map[T any, U any](items []T, apply func(T) U) []U {
	out := make([]U, 0, len(items))
	for _, item := range items {
		out = append(out, apply(item))
	}
	return out
}

func	tabbed() {}

func (c *Cart) Save(item string) {
	c.items = append(c.items, item)
}

func (Cart) Size() int {
	return 0
}

// func commented() {}
var label = "func quoted()"
var functional = 1
