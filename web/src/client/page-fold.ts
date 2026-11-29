type Point = { x: number; y: number };

// Match the gradient direction to the normal of the diagonal fold line.
const foldDirection = 245;
const radians = foldDirection * Math.PI / 180;
const normal = { x: Math.sin(radians), y: -Math.cos(radians) };

function polygon(points: Point[]) {
  return points.length < 3 ? 'polygon(0 0, 0 0, 0 0)' :
    `polygon(${points.map(({ x, y }) => `${x.toFixed(2)}px ${y.toFixed(2)}px`).join(', ')})`;
}

export function pageFold(width: number, height: number, progress: number) {
  const edge = progress * (-width * normal.x + height * normal.y);
  const distance = ({ x, y }: Point) => (x - width) * normal.x + y * normal.y - edge;
  const corners = [{ x: 0, y: 0 }, { x: width, y: 0 }, { x: width, y: height }, { x: 0, y: height }];
  const sheet: Point[] = [];
  const back: Point[] = [];
  let previous = corners[corners.length - 1];
  let previousDistance = distance(previous);

  for (const corner of corners) {
    const currentDistance = distance(corner);
    if ((previousDistance < 0) !== (currentDistance < 0)) {
      const fraction = previousDistance / (previousDistance - currentDistance);
      const intersection = {
        x: previous.x + (corner.x - previous.x) * fraction,
        y: previous.y + (corner.y - previous.y) * fraction
      };
      sheet.push(intersection);
      back.push(intersection);
    }
    if (currentDistance >= 0) {
      sheet.push(corner);
    } else {
      // Reflect the part that has turned over across the crease.
      back.push({ x: corner.x - 2 * currentDistance * normal.x, y: corner.y - 2 * currentDistance * normal.y });
    }
    previous = corner;
    previousDistance = currentDistance;
  }

  return { sheet: polygon(sheet), back: polygon(back), edge: edge + 'px', direction: foldDirection + 'deg' };
}
