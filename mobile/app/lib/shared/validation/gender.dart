/// The genders the server accepts (shared/constants/gender.js), in the
/// order the pickers list them.
const genderOptions = <({String value, String label})>[
  (value: 'MALE', label: 'Male'),
  (value: 'FEMALE', label: 'Female'),
  (value: 'NON_BINARY', label: 'Non-binary'),
  (value: 'PREFER_NOT_TO_SAY', label: 'Prefer not to say'),
];

bool isValidGender(String? value) => genderOptions.any((option) => option.value == value);
