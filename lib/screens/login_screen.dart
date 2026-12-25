import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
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
  bool _initializeMode = false;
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
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.controller.login(
        serverUrl: server,
        username: username,
        password: password,
        initialize: _initializeMode,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _initializeMode && error.statusCode == 409
            ? '该服务器已经初始化过，请直接登录'
            : error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '登录失败：$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: RDriveBrandMark(size: 54),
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
                        const SizedBox(height: 6),
                        Text(
                          '你的私有云盘，随时随地访问',
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.mutedForeground,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 26),
                        RDriveCard(
                          padding: const EdgeInsets.all(18),
                          borderRadius: 16,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              RDriveTextField(
                                controller: _serverController,
                                label: '服务器地址',
                                hintText: 'http://127.0.0.1:7331',
                                prefixIcon: PhosphorIconsRegular.link,
                                keyboardType: TextInputType.url,
                                textInputAction: TextInputAction.next,
                                enabled: !_loading,
                              ),
                              const SizedBox(height: 14),
                              RDriveTextField(
                                controller: _usernameController,
                                label: '用户名',
                                hintText: '输入用户名',
                                prefixIcon: PhosphorIconsRegular.user,
                                textInputAction: TextInputAction.next,
                                enabled: !_loading,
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
                                enabled: !_loading,
                                suffix: RDriveIconButton(
                                  icon: _obscure
                                      ? PhosphorIconsRegular.eye
                                      : PhosphorIconsRegular.eyeSlash,
                                  size: 32,
                                  iconSize: 17,
                                  color: colors.mutedForeground,
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.destructive.withValues(
                                      alpha: 0.1,
                                    ),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: colors.destructive.withValues(
                                        alpha: 0.25,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(top: 1),
                                        child: Icon(
                                          PhosphorIconsRegular.warningCircle,
                                          size: 16,
                                          color: colors.destructive,
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          _error!,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: colors.destructive,
                                            height: 1.4,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 18),
                              RDriveButton(
                                label: _initializeMode ? '初始化并登录' : '登录',
                                icon: PhosphorIconsRegular.arrowRight,
                                loading: _loading,
                                expanded: true,
                                onPressed: _loading ? null : _submit,
                              ),
                              const SizedBox(height: 12),
                              Center(
                                child: RDrivePressable(
                                  onTap: _loading
                                      ? null
                                      : () => setState(() {
                                          _initializeMode = !_initializeMode;
                                          _error = null;
                                        }),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 5,
                                    ),
                                    child: Text(
                                      _initializeMode
                                          ? '已有账号？返回登录'
                                          : '首次部署？初始化管理员账号',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: colors.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '手机与电脑需连接到同一网络，服务器地址填 RDrive 的访问地址',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.mutedForeground.withValues(
                              alpha: 0.85,
                            ),
                            height: 1.5,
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
