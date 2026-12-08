import 'package:flutter/foundation.dart' show debugPrint;

import '../../models/interactive_video.dart';

/// Safe evaluator for Bilibili Stein interactive video `hidden_vars`,
/// `condition` predicates, and `native_action` variable updates.
abstract final class InteractiveScriptEngine {
  static String varKey(InteractiveHiddenVar variable) =>
      variable.idV2.isNotEmpty ? variable.idV2 : variable.id;

  /// Merges server `hidden_vars` into the active runtime map while preserving
  /// local values when `skipOverwrite` is enabled.
  static Map<String, InteractiveHiddenVar> mergeVariables(
    Map<String, InteractiveHiddenVar> current,
    List<InteractiveHiddenVar> incoming,
  ) {
    final next = Map<String, InteractiveHiddenVar>.from(current);
    for (final item in incoming) {
      final key = varKey(item);
      if (key.isEmpty) continue;
      final existing = _lookupVar(next, key) ?? _lookupVar(next, item.id);
      if (existing != null && item.skipOverwrite) {
        next[key] = item.copyWith(value: existing.value);
      } else {
        next[key] = item;
      }
    }
    return next;
  }

  /// Evaluates a condition string such as `$score >= 10 && $flag == 1`.
  /// Blank expressions evaluate to `true`; malformed expressions fail open so
  /// unexpected creator syntax never soft-locks playback.
  static bool evaluateCondition(
    String expression,
    Map<String, InteractiveHiddenVar> vars,
  ) {
    final trimmed = expression.trim();
    if (trimmed.isEmpty) return true;
    try {
      final tokens = _tokenize(trimmed);
      if (tokens.isEmpty) return true;
      final parser = _ExprParser(tokens, vars);
      final value = parser.parseExpression();
      if (!parser.isAtEnd) {
        debugPrint('[stein] unparsed tail in condition "$trimmed"');
        return true;
      }
      return value.abs() > 1e-9;
    } catch (error) {
      debugPrint('[stein] failed to evaluate condition "$trimmed": $error');
      return true;
    }
  }

  /// Applies semicolon-separated variable updates such as `$v = $v + 1`.
  static Map<String, InteractiveHiddenVar> applyNativeAction(
    String action,
    Map<String, InteractiveHiddenVar> vars,
  ) {
    final trimmed = action.trim();
    if (trimmed.isEmpty) return vars;
    final next = Map<String, InteractiveHiddenVar>.from(vars);
    for (final rawStmt in trimmed.split(';')) {
      final stmt = rawStmt.trim();
      if (stmt.isEmpty) continue;
      final match = RegExp(
        r'^(\$?[A-Za-z0-9_@.-]+)\s*(\+=|-=|\*=|/=|=)\s*(.+)$',
      ).firstMatch(stmt);
      if (match == null) {
        debugPrint('[stein] ignored native_action statement: "$stmt"');
        continue;
      }
      final rawTarget = match.group(1)!;
      final op = match.group(2)!;
      final rhsExpr = match.group(3)!.trim();
      try {
        final tokens = _tokenize(rhsExpr);
        final parser = _ExprParser(tokens, next);
        final rhs = parser.parseExpression();
        if (!parser.isAtEnd) continue;

        final existing = _lookupVar(next, rawTarget);
        final key = existing != null ? varKey(existing) : rawTarget;
        final currentVal = existing?.value ?? 0.0;
        final updatedVal = switch (op) {
          '=' => rhs,
          '+=' => currentVal + rhs,
          '-=' => currentVal - rhs,
          '*=' => currentVal * rhs,
          '/=' => rhs.abs() < 1e-9 ? currentVal : currentVal / rhs,
          _ => rhs,
        };
        if (existing != null) {
          next[key] = existing.copyWith(value: updatedVal);
        } else {
          next[key] = InteractiveHiddenVar(
            id: rawTarget,
            idV2: rawTarget,
            name: rawTarget,
            type: 1,
            value: updatedVal,
          );
        }
      } catch (error) {
        debugPrint('[stein] failed native_action "$stmt": $error');
      }
    }
    return next;
  }

  static List<InteractiveChoice> filterVisibleChoices(
    List<InteractiveChoice> choices,
    Map<String, InteractiveHiddenVar> vars,
  ) => [
    for (final choice in choices)
      if (!choice.isHidden && evaluateCondition(choice.condition, vars)) choice,
  ];

  static InteractiveHiddenVar? _lookupVar(
    Map<String, InteractiveHiddenVar> vars,
    String rawName,
  ) {
    final direct = vars[rawName];
    if (direct != null) return direct;
    final bare = rawName.startsWith(r'$') ? rawName.substring(1) : rawName;
    final prefixed = rawName.startsWith(r'$') ? rawName : '\$$rawName';
    for (final entry in vars.entries) {
      final v = entry.value;
      if (entry.key == bare ||
          entry.key == prefixed ||
          v.id == rawName ||
          v.id == bare ||
          v.idV2 == rawName ||
          v.idV2 == prefixed) {
        return v;
      }
    }
    return null;
  }

  static List<_Token> _tokenize(String input) {
    final tokens = <_Token>[];
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        i++;
        continue;
      }
      if (i + 1 < input.length) {
        final two = input.substring(i, i + 2);
        if (const {'&&', '||', '==', '!=', '>=', '<='}.contains(two)) {
          tokens.add(_Token(_TokenKind.op, two));
          i += 2;
          continue;
        }
      }
      if ('+-*/%()!><='.contains(ch)) {
        if (ch == '(') {
          tokens.add(const _Token(_TokenKind.lparen, '('));
        } else if (ch == ')') {
          tokens.add(const _Token(_TokenKind.rparen, ')'));
        } else {
          tokens.add(_Token(_TokenKind.op, ch == '=' ? '==' : ch));
        }
        i++;
        continue;
      }
      if (_isDigit(ch) ||
          (ch == '.' && i + 1 < input.length && _isDigit(input[i + 1]))) {
        final start = i;
        while (i < input.length && (_isDigit(input[i]) || input[i] == '.')) {
          i++;
        }
        tokens.add(_Token(_TokenKind.number, input.substring(start, i)));
        continue;
      }
      if (ch == r'$' || _isIdentChar(ch)) {
        final start = i;
        i++;
        while (i < input.length && (_isIdentChar(input[i]) || input[i] == '@' || input[i] == '-')) {
          // Stop before '-' when it appears as binary subtraction after a valid var
          // name unless already inside an id containing `-` like `v-H7g@PG2EVS`.
          if (input[i] == '-' && !input.substring(start, i).startsWith('v')) {
            break;
          }
          i++;
        }
        final lexeme = input.substring(start, i);
        if (lexeme == 'true') {
          tokens.add(const _Token(_TokenKind.number, '1'));
        } else if (lexeme == 'false') {
          tokens.add(const _Token(_TokenKind.number, '0'));
        } else {
          tokens.add(_Token(_TokenKind.ident, lexeme));
        }
        continue;
      }
      throw FormatException('Unexpected character "$ch" in "$input"');
    }
    return tokens;
  }

  static bool _isDigit(String ch) {
    final code = ch.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }

  static bool _isIdentChar(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        (code >= 48 && code <= 57) ||
        ch == '_';
  }
}

enum _TokenKind { number, ident, op, lparen, rparen }

class _Token {
  const _Token(this.kind, this.lexeme);

  final _TokenKind kind;
  final String lexeme;
}

class _ExprParser {
  _ExprParser(this.tokens, this.vars);

  final List<_Token> tokens;
  final Map<String, InteractiveHiddenVar> vars;
  int _pos = 0;

  bool get isAtEnd => _pos >= tokens.length;

  _Token get _peek => tokens[_pos];

  bool _matchOp(String op) {
    if (!isAtEnd && _peek.kind == _TokenKind.op && _peek.lexeme == op) {
      _pos++;
      return true;
    }
    return false;
  }

  double parseExpression() => _parseOr();

  double _parseOr() {
    var left = _parseAnd();
    while (_matchOp('||')) {
      final right = _parseAnd();
      left = (left.abs() > 1e-9 || right.abs() > 1e-9) ? 1.0 : 0.0;
    }
    return left;
  }

  double _parseAnd() {
    var left = _parseEquality();
    while (_matchOp('&&')) {
      final right = _parseEquality();
      left = (left.abs() > 1e-9 && right.abs() > 1e-9) ? 1.0 : 0.0;
    }
    return left;
  }

  double _parseEquality() {
    var left = _parseComparison();
    while (true) {
      if (_matchOp('==')) {
        final right = _parseComparison();
        left = (left - right).abs() < 1e-9 ? 1.0 : 0.0;
      } else if (_matchOp('!=')) {
        final right = _parseComparison();
        left = (left - right).abs() >= 1e-9 ? 1.0 : 0.0;
      } else {
        break;
      }
    }
    return left;
  }

  double _parseComparison() {
    var left = _parseTerm();
    while (true) {
      if (_matchOp('>=')) {
        final right = _parseTerm();
        left = left >= right - 1e-9 ? 1.0 : 0.0;
      } else if (_matchOp('<=')) {
        final right = _parseTerm();
        left = left <= right + 1e-9 ? 1.0 : 0.0;
      } else if (_matchOp('>')) {
        final right = _parseTerm();
        left = left > right ? 1.0 : 0.0;
      } else if (_matchOp('<')) {
        final right = _parseTerm();
        left = left < right ? 1.0 : 0.0;
      } else {
        break;
      }
    }
    return left;
  }

  double _parseTerm() {
    var left = _parseFactor();
    while (true) {
      if (_matchOp('+')) {
        left += _parseFactor();
      } else if (_matchOp('-')) {
        left -= _parseFactor();
      } else {
        break;
      }
    }
    return left;
  }

  double _parseFactor() {
    var left = _parseUnary();
    while (true) {
      if (_matchOp('*')) {
        left *= _parseUnary();
      } else if (_matchOp('/')) {
        final right = _parseUnary();
        left = right.abs() < 1e-9 ? 0.0 : left / right;
      } else if (_matchOp('%')) {
        final right = _parseUnary();
        left = right.abs() < 1e-9 ? 0.0 : left % right;
      } else {
        break;
      }
    }
    return left;
  }

  double _parseUnary() {
    if (_matchOp('!')) {
      return _parseUnary().abs() > 1e-9 ? 0.0 : 1.0;
    }
    if (_matchOp('-')) {
      return -_parseUnary();
    }
    if (_matchOp('+')) {
      return _parseUnary();
    }
    return _parsePrimary();
  }

  double _parsePrimary() {
    if (isAtEnd) {
      throw const FormatException('Unexpected end of expression');
    }
    final token = tokens[_pos++];
    switch (token.kind) {
      case _TokenKind.number:
        return double.parse(token.lexeme);
      case _TokenKind.ident:
        final found = InteractiveScriptEngine._lookupVar(vars, token.lexeme);
        return found?.value ?? 0.0;
      case _TokenKind.lparen:
        final inner = parseExpression();
        if (isAtEnd || tokens[_pos].kind != _TokenKind.rparen) {
          throw const FormatException('Missing closing parenthesis');
        }
        _pos++;
        return inner;
      case _TokenKind.op:
      case _TokenKind.rparen:
        throw FormatException('Unexpected token "${token.lexeme}"');
    }
  }
}
