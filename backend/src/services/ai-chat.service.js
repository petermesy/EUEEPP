const { HttpError } = require('../errors/http-error');

const UUID = /^[\da-f]{8}-[\da-f]{4}-[1-8][\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/i;

function createAiChatService({ prisma }) {
  async function sync({ userId, chats, deletedConversationIds = [] }) {
    if (
      !UUID.test(userId) ||
      !Array.isArray(chats) ||
      chats.length > 100 ||
      !Array.isArray(deletedConversationIds) ||
      deletedConversationIds.length > 100 ||
      deletedConversationIds.some((id) => !UUID.test(id))
    ) {
      throw new HttpError(400, 'The chat sync request is invalid.');
    }

    await prisma.$transaction(async (transaction) => {
      for (const id of deletedConversationIds) {
        await transaction.aiChatConversation.deleteMany({
          where: { id, userId },
        });
      }
      for (const item of chats) {
        const conversation = item?.conversation;
        const messages = item?.messages;
        if (
          !conversation ||
          !UUID.test(conversation.id) ||
          typeof conversation.title !== 'string' ||
          conversation.title.length > 160 ||
          !Array.isArray(messages) ||
          messages.length > 1000
        ) {
          throw new HttpError(400, 'The chat sync request is invalid.');
        }
        const createdAt = validDate(conversation.createdAt);
        const updatedAt = validDate(conversation.updatedAt);
        const existing = await transaction.aiChatConversation.findUnique({
          where: { id: conversation.id },
        });
        if (existing && existing.userId !== userId) {
          throw new HttpError(403, 'This chat does not belong to your account.');
        }
        if (!existing) {
          await transaction.aiChatConversation.create({
            data: {
              id: conversation.id,
              userId,
              title: conversation.title,
              createdAt,
              updatedAt,
            },
          });
        } else if (updatedAt > existing.updatedAt) {
          await transaction.aiChatConversation.update({
            where: { id: conversation.id },
            data: { title: conversation.title, updatedAt },
          });
        }

        const preparedMessages = messages.map((message) => {
          if (
            !message ||
            !UUID.test(message.id) ||
            !['user', 'assistant'].includes(message.role) ||
            typeof message.content !== 'string' ||
            message.content.trim().length === 0 ||
            message.content.length > 12000 ||
            (message.citations !== undefined &&
              message.citations !== null &&
              !Array.isArray(message.citations))
          ) {
            throw new HttpError(400, 'A synced chat message is invalid.');
          }
          return {
            id: message.id,
            conversationId: conversation.id,
            role: message.role,
            content: message.content,
            citations: message.citations ?? undefined,
            createdAt: validDate(message.createdAt),
          };
        });
        const existingMessages = preparedMessages.length
          ? await transaction.aiChatMessage.findMany({
            where: { id: { in: preparedMessages.map((message) => message.id) } },
            select: { id: true, conversationId: true },
          })
          : [];
        if (
          existingMessages.some((message) => message.conversationId !== conversation.id)
        ) {
          throw new HttpError(403, 'A synced message does not belong to this chat.');
        }
        if (preparedMessages.length) {
          await transaction.aiChatMessage.createMany({
            data: preparedMessages,
            skipDuplicates: true,
          });
        }
      }
    });

    const conversations = await prisma.aiChatConversation.findMany({
      where: { userId },
      orderBy: [{ updatedAt: 'desc' }, { id: 'asc' }],
      include: { messages: { orderBy: [{ createdAt: 'asc' }, { id: 'asc' }] } },
    });
    return {
      chats: conversations.map((conversation) => ({
        conversation: {
          id: conversation.id,
          title: conversation.title,
          createdAt: conversation.createdAt.toISOString(),
          updatedAt: conversation.updatedAt.toISOString(),
          isSynced: true,
        },
        messages: conversation.messages.map((message) => ({
          id: message.id,
          role: message.role,
          content: message.content,
          citations: message.citations ?? [],
          createdAt: message.createdAt.toISOString(),
          isSynced: true,
        })),
      })),
    };
  }

  return { sync };
}

function validDate(value) {
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) {
    throw new HttpError(400, 'A synced chat timestamp is invalid.');
  }
  return date;
}

module.exports = { createAiChatService };
