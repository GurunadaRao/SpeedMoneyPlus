/// Mirrors the server's onboarding FSM (report §4). The server is the only authority on this value;
/// the client renders it and never advances it on its own.
enum OnboardingStatus {
  mobileVerified,
  emailVerified,
  profileCompleted,
  addressCompleted,
  biometricDecided,
  completed;

  static OnboardingStatus parse(String? value) =>
      values.firstWhere((s) => s.name == value, orElse: () => OnboardingStatus.mobileVerified);
}

class OnboardingSnapshot {
  const OnboardingSnapshot({required this.status, this.phone, this.email});

  final OnboardingStatus status;
  final String? phone;
  final String? email;

  OnboardingSnapshot copyWith({OnboardingStatus? status, String? email}) =>
      OnboardingSnapshot(status: status ?? this.status, phone: phone, email: email ?? this.email);
}

class ProfileInput {
  const ProfileInput({required this.firstName, required this.lastName, required this.dob, required this.gender});

  final String firstName;
  final String lastName;

  /// ISO `YYYY-MM-DD` (server format).
  final String dob;

  /// `male | female | other | prefer_not_to_say`
  final String gender;

  Map<String, dynamic> toJson() => {'firstName': firstName, 'lastName': lastName, 'dob': dob, 'gender': gender};
}

class AddressInput {
  const AddressInput({required this.line1, required this.city, required this.state, required this.pincode});

  final String line1;
  final String city;
  final String state;
  final String pincode;

  Map<String, dynamic> toJson() => {'line1': line1, 'city': city, 'state': state, 'pincode': pincode, 'country': 'IN'};
}
