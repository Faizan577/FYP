import 'package:flutter/material.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../models/cart_item.dart';
import '../../models/nursery.dart';
import '../../models/plant.dart';
import '../../providers/auth_scope.dart';
import '../../services/nursery_service.dart';
import '../../widgets/primary_button.dart';
import 'browse_plants_screen.dart';
import 'order_confirmation_screen.dart';

class BuyPlantScreen extends StatefulWidget {
  const BuyPlantScreen({
    super.key,
    required this.plant,
    this.nursery,
  });

  final Plant plant;
  final Nursery? nursery;

  @override
  State<BuyPlantScreen> createState() => _BuyPlantScreenState();
}

class _BuyPlantScreenState extends State<BuyPlantScreen> {
  final _service = NurseryService();
  final _notesController = TextEditingController();
  final _phoneController = TextEditingController();

  int _quantity = 1;
  bool _isSubmitting = false;
  bool _isCartLoading = true;
  bool _currentPlantSaved = false;
  bool _didLoadCart = false;
  String? _userId;
  String? _cartError;
  List<CartItem> _cartItems = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = AuthScope.of(context).profile;
    if (_phoneController.text.isEmpty &&
        user?.phone != null &&
        user!.phone.isNotEmpty &&
        user.phone != 'Not set') {
      _phoneController.text = user.phone;
    }
    if (!_didLoadCart) {
      _didLoadCart = true;
      _userId = user?.email ?? 'user_anonymous';
      _loadCart();
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _increment() {
    if (_quantity < widget.plant.quantity) {
      setState(() => _quantity++);
    }
  }

  void _decrement() {
    if (_quantity > 1) {
      setState(() => _quantity--);
    }
  }

  Future<void> _loadCart() async {
    final userId = _userId;
    if (userId == null) return;
    setState(() {
      _isCartLoading = true;
      _cartError = null;
    });
    try {
      final items = await _service.getCartItems(userId);
      if (!mounted) return;
      setState(() {
        _cartItems = items;
        if (_currentPlantSaved) {
          final currentItems = items
              .where((item) => item.plantId == widget.plant.id)
              .toList(growable: false);
          if (currentItems.isNotEmpty) {
            _quantity = currentItems.first.quantity;
          }
        }
        _isCartLoading = false;
      });
    } catch (error, stackTrace) {
      debugPrint('Could not load checkout cart: $error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _cartError = context.tr('Could not load your cart. Please try again.');
        _isCartLoading = false;
      });
    }
  }

  Future<void> _saveCurrentPlant() async {
    final userId = _userId;
    if (userId == null) throw StateError('The buyer account is unavailable.');

    if (_currentPlantSaved) {
      await _service.updateCartQuantity(
        userId: userId,
        plantId: widget.plant.id,
        quantity: _quantity,
      );
    } else {
      await _service.addToCart(
        userId: userId,
        plant: widget.plant,
        quantity: _quantity,
      );
      _currentPlantSaved = true;
    }
    await _loadCart();
    if (_cartError != null) {
      throw StateError(_cartError!);
    }
  }

  Future<void> _addMorePlants() async {
    setState(() => _isSubmitting = true);
    try {
      await _saveCurrentPlant();
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => const BrowsePlantsScreen(),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Could not add checkout plant to cart: $error\n$stackTrace');
      if (mounted) {
        _showActionError('Could not update your cart. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _placeOrder() async {
    setState(() => _isSubmitting = true);
    try {
      final user = AuthScope.of(context).profile;
      final userId = _userId!;
      await _saveCurrentPlant();
      if (!mounted) return;
      final orders = await _service.checkoutCart(
        userId: userId,
        buyerName:
            user?.name.isNotEmpty == true ? user!.name : 'Baghbani Customer',
        buyerPhone: _phoneController.text.trim().isNotEmpty
            ? _phoneController.text.trim()
            : (user?.phone ?? '0300 0000000'),
        pickupAddress: widget.nursery != null
            ? '${widget.nursery!.address}, ${widget.nursery!.city}'
            : 'Verified Nursery, Lahore',
        pickupNotes: _notesController.text.trim(),
      );

      if (!mounted) return;
      final totalPrice = orders.fold<double>(
        0,
        (total, order) => total + order.totalPrice,
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(
          builder: (_) => OrderConfirmationScreen(
            orders: orders,
            totalPrice: totalPrice,
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Could not place plant pickup orders: $error\n$stackTrace');
      if (mounted) {
        _showActionError('Could not place your order. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showActionError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.tr(message))),
    );
  }

  double get _cartTotal {
    final savedItemsTotal = _cartItems
        .where(
          (item) => !_currentPlantSaved || item.plantId != widget.plant.id,
        )
        .fold<double>(0, (total, item) => total + item.totalPrice);
    return savedItemsTotal + widget.plant.price * _quantity;
  }

  Widget _buildCartSummary() {
    final savedItems = _cartItems.where(
      (item) => !_currentPlantSaved || item.plantId != widget.plant.id,
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr('Plants in your order'),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.dark,
            ),
          ),
          const SizedBox(height: 12),
          for (final item in savedItems) ...[
            _cartItemRow(
              name: item.plantName,
              nursery: item.nurseryName,
              quantity: item.quantity,
              unitPrice: item.unitPrice,
            ),
            const Divider(height: 18),
          ],
          _cartItemRow(
            name: widget.plant.name,
            nursery: widget.nursery?.nurseryName ?? widget.plant.nurseryName,
            quantity: _quantity,
            unitPrice: widget.plant.price,
          ),
          if (_cartError != null) ...[
            const SizedBox(height: 8),
            Text(
              _cartError!,
              style: const TextStyle(color: Colors.red),
            ),
            TextButton(
              onPressed: _isCartLoading ? null : _loadCart,
              child: Text(context.tr('Try again')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cartItemRow({
    required String name,
    required String nursery,
    required int quantity,
    required double unitPrice,
  }) =>
      Row(
        children: [
          const Icon(Icons.local_florist_rounded,
              color: AppColors.primary, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  '$nursery • $quantity × Rs. ${unitPrice.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
          Text(
            'Rs. ${(quantity * unitPrice).toStringAsFixed(0)}',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final plant = widget.plant;
    final total = _cartTotal;
    final savedQuantity = _cartItems
        .where(
          (item) => !_currentPlantSaved || item.plantId != widget.plant.id,
        )
        .fold<int>(0, (count, item) => count + item.quantity);
    final totalQuantity = savedQuantity + _quantity;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        title: Text(context.tr('Checkout & Pickup')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
        children: [
          // Order Summary Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.borderLight),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.025),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: AppColors.soft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Center(
                    child: Icon(Icons.local_florist_rounded,
                        color: AppColors.primary, size: 36),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plant.name,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.dark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.nursery?.nurseryName ?? plant.nurseryName,
                        style: const TextStyle(
                            fontSize: 12.5, color: AppColors.muted),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Rs. ${plant.price.toStringAsFixed(0)} ${context.tr('each')}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _buildCartSummary(),
          const SizedBox(height: 20),

          // Quantity Selector Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('Select Quantity'),
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.dark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      context.tr('Max available: {count}').replaceAll(
                            '{count}',
                            '${plant.quantity}',
                          ),
                      style:
                          const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                  ],
                ),
                Row(
                  children: [
                    InkWell(
                      onTap: _decrement,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.cream,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Icon(Icons.remove,
                            size: 18, color: AppColors.dark),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        '$_quantity',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.dark,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: _increment,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.soft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.3)),
                        ),
                        child: const Icon(Icons.add,
                            size: 18, color: AppColors.primary),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Payment Method: Cash on Pickup
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border:
                  Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.soft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.payments_rounded,
                              color: AppColors.primary, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          context.tr('Payment Method'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.dark,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.soft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        context.tr('Cash on Pickup'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  context.tr(
                    'Pay at the nursery counter when collecting your plants. No advance online payment required.',
                  ),
                  style: TextStyle(
                      fontSize: 12.5, color: AppColors.muted, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Pickup Location Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.storefront_rounded,
                        color: AppColors.primary, size: 20),
                    SizedBox(width: 8),
                    Text(
                      context.tr('Pickup Address'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.dark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  widget.nursery != null
                      ? '${widget.nursery!.address}, ${widget.nursery!.city}'
                      : 'Main Road, Local Nursery Center, Lahore',
                  style: const TextStyle(
                      fontSize: 13.5,
                      color: AppColors.dark,
                      fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.nursery?.openingHours != null
                      ? '${context.tr('Opening Hours')}: ${widget.nursery!.openingHours}'
                      : context.tr('Daily: 8:00 AM - 7:00 PM'),
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Contact Phone & Note Input
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('Customer Contact Phone'),
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.dark),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    hintText: context.tr('e.g. 0300 1234567'),
                    prefixIcon: const Icon(Icons.phone_outlined,
                        color: AppColors.muted),
                    filled: true,
                    fillColor: AppColors.cream,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  context.tr('Pickup Note (Optional)'),
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.dark),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _notesController,
                  maxLines: 2,
                  decoration: InputDecoration(
                    hintText: context.tr('e.g. Will collect tomorrow evening'),
                    filled: true,
                    fillColor: AppColors.cream,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // Price Calculation Summary Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      context.tr('Plants in order'),
                      style: const TextStyle(color: AppColors.muted),
                    ),
                    Text('$totalQuantity',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      context.tr('Total to Pay on Pickup'),
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.dark),
                    ),
                    Text(
                      'Rs. ${total.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),

          // Place Order Button
          PrimaryButton(
            label: context.tr('Place Pickup Order'),
            icon: Icons.check_circle_rounded,
            busy: _isSubmitting,
            onPressed: _isSubmitting || _isCartLoading || _cartError != null
                ? null
                : _placeOrder,
          ),
          TextButton.icon(
            onPressed: _isSubmitting || _isCartLoading || _cartError != null
                ? null
                : _addMorePlants,
            icon: const Icon(Icons.add_shopping_cart_rounded),
            label: Text(context.tr('Add more items')),
          ),
        ],
      ),
    );
  }
}
