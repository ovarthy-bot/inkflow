import 'package:google_sign_in/google_sign_in.dart';
import 'dart:io';
void main() {
  final g = GoogleSignIn(clientId: 'a');
  g.signIn();
}