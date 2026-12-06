// Merchant access state methods now live directly in _FoodOrderingScreenState
// (food_ordering_screen.dart). This avoids calling State.setState from an
// extension, which triggers invalid_use_of_protected_member.
