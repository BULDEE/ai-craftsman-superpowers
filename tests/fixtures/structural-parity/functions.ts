export const run = (a: number, b: number, c: number, d: number): number => {
    return a + b + c + d;
};

export class Service {
    constructor(a: string, b: string, c: string, d: string) {
        this.a = a;
    }

    lookup(index: Map<string, number>, key: string, fallback: number): number {
        return index.get(key) ?? fallback;
    }
}

export function* walk(a: number, b: number, c: number, d: number) {
    yield a;
}

export function trailing(
    a: string,
    b: string,
    c: string,
): string {
    return a;
}

export function nested(rows: number[]): number {
    let total = 0;
    if (rows.length > 0) {
        for (const row of rows) {
            try {
                total += row;
            } catch (error) {
                total = 0;
            }
        }
    }
    return total;
}

export function label(user: { name: string }): string {
    return `name: ${ { value: user.name }.value } and ${ { } }`;
}
