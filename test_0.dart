import 'package:google_sign_in/google_sign_in.dart';
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}