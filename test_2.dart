import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}