export const handler = (a: number, b: number, c: number, d: number) => {
    return a + b + c + d;
};

export const outer = () => {
    return (x: number, y: number, z: number, w: number) => {
        return x + y + z + w;
    };
};
