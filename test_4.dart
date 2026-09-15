import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}