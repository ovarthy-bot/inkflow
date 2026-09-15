import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}