"""Stock levels for the shop, synced from the warehouse every night."""

from dataclasses import dataclass, field
from datetime import date


@dataclass
class Item:
    sku: str
    name: str
    stock: int = 0
    reserved: int = 0
    restock_on: date | None = None

    @property
    def available(self) -> int:
        return self.stock - self.reserved


@dataclass
class Inventory:
    items: dict[str, Item] = field(default_factory=dict)

    def add(self, item: Item) -> None:
        self.items[item.sku] = item

    def reserve(self, sku: str, count: int) -> bool:
        item = self.items.get(sku)
        if item is None or item.available < count:
            return False
        item.reserved += count
        return True

    def release(self, sku: str, count: int) -> None:
        self.items[sku].reserved -= count

    def low_stock(self, threshold: int = 5) -> list[Item]:
        return sorted(
            (item for item in self.items.values() if item.available <= threshold),
            key=lambda item: item.available,
        )

    def sync(self, counts: dict[str, int]) -> list[str]:
        """Sets stock from the warehouse's counts, returning SKUs it does not know."""
        unknown = []
        for sku, count in counts.items():
            if sku in self.items:
                self.items[sku].stock = count
            else:
                unknown.append(sku)
        return unknown


if __name__ == "__main__":
    inventory = Inventory()
    inventory.add(Item("MUG-01", "Mug", stock=12))
    inventory.add(Item("SOCK-02", "Socks", stock=3))
    print([item.name for item in inventory.low_stock()])
