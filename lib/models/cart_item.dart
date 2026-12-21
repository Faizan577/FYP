class CartItem {
  const CartItem({
    required this.id,
    required this.plantId,
    required this.plantName,
    required this.plantImage,
    required this.nurseryId,
    required this.nurseryName,
    required this.quantity,
    required this.unitPrice,
  });

  final int id;
  final String plantId;
  final String plantName;
  final String plantImage;
  final String nurseryId;
  final String nurseryName;
  final int quantity;
  final double unitPrice;

  double get totalPrice => quantity * unitPrice;
}
