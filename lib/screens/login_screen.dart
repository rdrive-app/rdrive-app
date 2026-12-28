import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../l10n/rdrive_strings.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_ui.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _serverController;
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(
      text: widget.controller.serverUrl,
    );
  }

  @override
  void dispose() {
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;
    final server = _serverController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (server.isEmpty) {
      setState(() => _error = '请输入服务器地址');
      return;
    }
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入用户名和密码');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    String? nextError;
    try {
      await widget.controller.login(
        serverUrl: server,
        username: username,
        password: password,
      );
    } on ApiException catch (error) {
      nextError = error.message;
    } catch (error) {
      nextError = '登录失败：$error';
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = nextError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 22,
                right: 22,
                top: 28,
                bottom: 24 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 52,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const RDriveBrandMark(size: 54),
                            const Spacer(),
                            RDriveButton(
                              label:
                                  widget.controller.language ==
                                      RDriveLanguage.en
                                  ? '简体中文'
                                  : 'English',
                              compact: true,
                              variant: RDriveButtonVariant.secondary,
                              onPressed: () => widget.controller.setLanguage(
                                widget.controller.language == RDriveLanguage.en
                                    ? RDriveLanguage.zhHans
                                    : RDriveLanguage.en,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'RDrive',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            color: colors.foreground,
                            letterSpacing: -0.6,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 22),
                        RDriveCard(
                          padding: const EdgeInsets.all(18),
                          borderRadius: 16,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AbsorbPointer(
                                absorbing: _loading,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    RDriveTextField(
                                      controller: _serverController,
                                      label: '服务器地址',
                                      hintText: 'http://127.0.0.1:2778',
                                      prefixIcon: PhosphorIconsRegular.link,
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.next,
                                    ),
                                    const SizedBox(height: 14),
                                    RDriveTextField(
                                      controller: _usernameController,
                                      label: '用户名',
                                      hintText: '输入用户名',
                                      prefixIcon: PhosphorIconsRegular.user,
                                      textInputAction: TextInputAction.next,
                                    ),
                                    const SizedBox(height: 14),
                                    RDriveTextField(
                                      controller: _passwordController,
                                      label: '密码',
                                      hintText: '输入密码',
                                      prefixIcon: PhosphorIconsRegular.lock,
                                      obscureText: _obscure,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _submit(),
                                      suffix: RDriveIconButton(
                                        icon: _obscure
                                            ? PhosphorIconsRegular.eye
                                            : PhosphorIconsRegular.eyeSlash,
                                        size: 32,
                                        iconSize: 17,
                                        color: colors.mutedForeground,
                                        onPressed: () => setState(
                                          () => _obscure = !_obscure,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 50,
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  transitionBuilder: (child, animation) {
                                    return FadeTransition(
                                      opacity: animation,
                                      child: SlideTransition(
                                        position: Tween<Offset>(
                                          begin: const Offset(0, -0.06),
                                          end: Offset.zero,
                                        ).animate(animation),
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: _error == null
                                      ? const SizedBox(
                                          key: ValueKey('login-error-empty'),
                                        )
                                      : Semantics(
                                          key: ValueKey(_error),
                                          liveRegion: true,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 11,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.destructive
                                                  .withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                              border: Border.all(
                                                color: colors.destructive
                                                    .withValues(alpha: 0.25),
                                              ),
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  PhosphorIconsRegular
                                                      .warningCircle,
                                                  size: 16,
                                                  color: colors.destructive,
                                                ),
                                                const SizedBox(width: 7),
                                                Expanded(
                                                  child: Text(
                                                    _error!,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      color: colors.destructive,
                                                      height: 1.35,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              RDriveButton(
                                label: '登录',
                                icon: PhosphorIconsRegular.arrowRight,
                                loading: _loading,
                                expanded: true,
                                onPressed: _submit,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
