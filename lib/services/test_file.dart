import 'package:google_sign_in/google_sign_in.dart';
void main() async {
  final g = GoogleSignIn();
  final a = await g.signIn();
  print(a);
}
