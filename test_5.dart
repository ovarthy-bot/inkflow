import 'package:google_sign_in/google_sign_in.dart';
import 'package:path/path.dart' as p;
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}