CREATE TABLE "ai_chat_conversations" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "title" VARCHAR(160) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "ai_chat_conversations_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "ai_chat_messages" (
    "id" UUID NOT NULL,
    "conversationId" UUID NOT NULL,
    "role" VARCHAR(16) NOT NULL,
    "content" TEXT NOT NULL,
    "citations" JSONB,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ai_chat_messages_pkey" PRIMARY KEY ("id")
);

CREATE INDEX "ai_chat_conversations_userId_updatedAt_idx"
    ON "ai_chat_conversations"("userId", "updatedAt");
CREATE INDEX "ai_chat_messages_conversationId_createdAt_idx"
    ON "ai_chat_messages"("conversationId", "createdAt");

ALTER TABLE "ai_chat_conversations"
    ADD CONSTRAINT "ai_chat_conversations_userId_fkey"
    FOREIGN KEY ("userId") REFERENCES "users"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "ai_chat_messages"
    ADD CONSTRAINT "ai_chat_messages_conversationId_fkey"
    FOREIGN KEY ("conversationId") REFERENCES "ai_chat_conversations"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
